"""4-bit NF4 QLoRA fine-tuning script for Qwen2.5-3B-Instruct on Smart-Track-AI data.

Targets ``Qwen/Qwen2.5-3B-Instruct`` by default using PyTorch, ``transformers``,
``peft``, ``trl`` (``SFTTrainer``), and ``bitsandbytes`` (4-bit NF4).
Requires a CUDA-capable GPU; if CUDA is unavailable, exits with guidance for
running on Colab / cloud GPUs and converting the merged model to GGUF for Ollama.
"""

from __future__ import annotations

import argparse
import dataclasses
import inspect
from pathlib import Path
import sys
from typing import Any

DEFAULT_BASE_MODEL = "Qwen/Qwen2.5-3B-Instruct"
_FINETUNE_DIR = Path(__file__).resolve().parent

NO_CUDA_MESSAGE = (
    "CUDA GPU is not available on this machine. 4-bit NF4 QLoRA fine-tuning requires "
    "an NVIDIA CUDA GPU (e.g., T4 / L4 / A10G with >= 12 GB VRAM).\n"
    "Recommended workflow:\n"
    "  1. Run `build_dataset.py` locally to generate `train.jsonl` and `val.jsonl`.\n"
    "  2. Upload `train.jsonl`, `val.jsonl`, and `train_qwen_lora.py` to Google Colab "
    "or a cloud GPU instance and run with `--merge-for-ollama`.\n"
    "  3. Convert the merged HuggingFace checkpoint to GGUF using llama.cpp's "
    "`convert_hf_to_gguf.py` (and quantize to Q4_K_M), then import into Ollama via "
    "`ollama create smart-track-qwen -f Modelfile`."
)


def ensure_cuda_available() -> None:
    """Verify CUDA is available; raise RuntimeError with actionable guidance otherwise."""
    try:
        import torch
    except ImportError as exc:
        raise RuntimeError(
            "PyTorch is not installed in this environment.\n" + NO_CUDA_MESSAGE
        ) from exc

    if not torch.cuda.is_available():
        raise RuntimeError(NO_CUDA_MESSAGE)


def _format_chatml_records(
    examples: dict[str, list[Any]],
    tokenizer: Any,
) -> list[str]:
    """Render ChatML ``messages`` lists using the model's chat template."""
    texts: list[str] = []
    for messages in examples["messages"]:
        texts.append(
            tokenizer.apply_chat_template(
                messages,
                tokenize=False,
                add_generation_prompt=False,
            )
        )
    return texts


def train(
    base_model: str = DEFAULT_BASE_MODEL,
    train_file: str | Path = _FINETUNE_DIR / "data" / "train.jsonl",
    val_file: str | Path = _FINETUNE_DIR / "data" / "val.jsonl",
    output_dir: str | Path = _FINETUNE_DIR / "outputs" / "smart-track-qwen-lora",
    epochs: int = 3,
    lora_r: int = 16,
    lora_alpha: int = 32,
    batch_size: int = 2,
    learning_rate: float = 2e-4,
    max_seq_length: int = 2048,
    merge_for_ollama: bool = False,
) -> Path:
    """Run 4-bit NF4 QLoRA fine-tuning and optionally merge weights for GGUF export."""
    ensure_cuda_available()

    from datasets import load_dataset
    from peft import LoraConfig, PeftModel, get_peft_model, prepare_model_for_kbit_training
    import torch
    from transformers import AutoModelForCausalLM, AutoTokenizer, BitsAndBytesConfig
    from trl import SFTConfig, SFTTrainer

    train_path = Path(train_file)
    val_path = Path(val_file)
    out_path = Path(output_dir)
    if not train_path.exists():
        raise FileNotFoundError(
            f"Training file not found: {train_path}. Run build_dataset.py first."
        )

    out_path.mkdir(parents=True, exist_ok=True)

    major, _ = torch.cuda.get_device_capability(0)
    use_bf16 = major >= 8
    compute_dtype = torch.bfloat16 if use_bf16 else torch.float16

    bnb_config = BitsAndBytesConfig(
        load_in_4bit=True,
        bnb_4bit_quant_type="nf4",
        bnb_4bit_use_double_quant=True,
        bnb_4bit_compute_dtype=compute_dtype,
    )

    tokenizer = AutoTokenizer.from_pretrained(base_model, trust_remote_code=True)
    if tokenizer.pad_token is None:
        tokenizer.pad_token = tokenizer.eos_token
    tokenizer.padding_side = "right"

    import transformers

    transformers_major = int(transformers.__version__.split(".")[0])
    dtype_key = "dtype" if transformers_major >= 5 else "torch_dtype"

    model = AutoModelForCausalLM.from_pretrained(
        base_model,
        quantization_config=bnb_config,
        device_map="auto",
        trust_remote_code=True,
        **{dtype_key: compute_dtype},
    )
    model.config.use_cache = False
    model.config.torch_dtype = compute_dtype
    model = prepare_model_for_kbit_training(model)

    lora_config = LoraConfig(
        r=lora_r,
        lora_alpha=lora_alpha,
        lora_dropout=0.05,
        bias="none",
        task_type="CAUSAL_LM",
        target_modules=[
            "q_proj",
            "k_proj",
            "v_proj",
            "o_proj",
            "gate_proj",
            "up_proj",
            "down_proj",
        ],
    )
    model = get_peft_model(model, lora_config)
    if not use_bf16:
        for param in model.parameters():
            if param.requires_grad:
                param.data = param.data.to(torch.float32)
            elif param.dtype == torch.bfloat16:
                param.data = param.data.to(torch.float16)
        for buf in model.buffers():
            if buf.dtype == torch.bfloat16:
                buf.data = buf.data.to(torch.float16)

    data_files: dict[str, str] = {"train": str(train_path)}
    has_val = val_path.exists()
    if has_val:
        data_files["validation"] = str(val_path)

    dataset = load_dataset("json", data_files=data_files)
    dataset = dataset.map(
        lambda row: {
            "text": tokenizer.apply_chat_template(
                row["messages"],
                tokenize=False,
                add_generation_prompt=False,
            )
        }
    )

    sft_fields = {f.name for f in dataclasses.fields(SFTConfig)}
    # On GPUs without native BF16 (e.g. T4 SM 7.5), disable AMP GradScaler (fp16=False, bf16=False)
    # so bitsandbytes computes 4-bit layers in fp16 while trainable LoRA adapters train stably in fp32.
    sft_kwargs: dict[str, Any] = {
        "output_dir": str(out_path),
        "num_train_epochs": epochs,
        "per_device_train_batch_size": batch_size,
        "gradient_accumulation_steps": 4,
        "learning_rate": learning_rate,
        "lr_scheduler_type": "cosine",
        "warmup_steps": 2,
        "logging_steps": 5,
        "save_strategy": "epoch",
        "eval_strategy": "epoch" if has_val else "no",
        "bf16": use_bf16,
        "fp16": False,
        "report_to": "none",
    }
    if "max_length" in sft_fields:
        sft_kwargs["max_length"] = max_seq_length
    elif "max_seq_length" in sft_fields:
        sft_kwargs["max_seq_length"] = max_seq_length
    if "dataset_text_field" in sft_fields:
        sft_kwargs["dataset_text_field"] = "text"

    sft_config = SFTConfig(**{k: v for k, v in sft_kwargs.items() if k in sft_fields})

    trainer_params = inspect.signature(SFTTrainer.__init__).parameters
    trainer_kwargs: dict[str, Any] = {
        "model": model,
        "args": sft_config,
        "train_dataset": dataset["train"],
        "eval_dataset": dataset["validation"] if has_val else None,
    }
    if "processing_class" in trainer_params:
        trainer_kwargs["processing_class"] = tokenizer
    elif "tokenizer" in trainer_params:
        trainer_kwargs["tokenizer"] = tokenizer
    if "dataset_text_field" in trainer_params and "dataset_text_field" not in sft_fields:
        trainer_kwargs["dataset_text_field"] = "text"

    trainer = SFTTrainer(**trainer_kwargs)

    trainer.train()

    adapter_dir = out_path / "adapter"
    trainer.model.save_pretrained(str(adapter_dir))
    tokenizer.save_pretrained(str(adapter_dir))

    if merge_for_ollama:
        merged_dir = out_path / "merged"
        merged_dir.mkdir(parents=True, exist_ok=True)
        base_fp16 = AutoModelForCausalLM.from_pretrained(
            base_model,
            device_map="auto",
            trust_remote_code=True,
            **{dtype_key: torch.float16},
        )
        merged_model = PeftModel.from_pretrained(base_fp16, str(adapter_dir))
        merged_model = merged_model.merge_and_unload()
        merged_model.save_pretrained(str(merged_dir), safe_serialization=True)
        tokenizer.save_pretrained(str(merged_dir))
        print(
            f"Merged HuggingFace model saved to {merged_dir}.\n"
            "Next: convert to GGUF with llama.cpp `convert_hf_to_gguf.py` for Ollama."
        )
        return merged_dir

    return adapter_dir


def _parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="4-bit NF4 QLoRA fine-tuning for Smart-Track-AI Qwen2.5-3B-Instruct."
    )
    parser.add_argument("--base-model", type=str, default=DEFAULT_BASE_MODEL)
    parser.add_argument(
        "--train-file",
        type=Path,
        default=_FINETUNE_DIR / "data" / "train.jsonl",
    )
    parser.add_argument(
        "--val-file",
        type=Path,
        default=_FINETUNE_DIR / "data" / "val.jsonl",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=_FINETUNE_DIR / "outputs" / "smart-track-qwen-lora",
    )
    parser.add_argument("--epochs", type=int, default=3)
    parser.add_argument("--lora-r", type=int, default=16)
    parser.add_argument("--lora-alpha", type=int, default=32)
    parser.add_argument("--batch-size", type=int, default=2)
    parser.add_argument("--learning-rate", type=float, default=2e-4)
    parser.add_argument("--max-seq-length", type=int, default=2048)
    parser.add_argument(
        "--merge-for-ollama",
        action="store_true",
        help="Merge LoRA adapter into base weights for llama.cpp GGUF conversion.",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> None:
    """CLI entrypoint for QLoRA fine-tuning."""
    args = _parse_args(argv)
    try:
        result_path = train(
            base_model=args.base_model,
            train_file=args.train_file,
            val_file=args.val_file,
            output_dir=args.output_dir,
            epochs=args.epochs,
            lora_r=args.lora_r,
            lora_alpha=args.lora_alpha,
            batch_size=args.batch_size,
            learning_rate=args.learning_rate,
            max_seq_length=args.max_seq_length,
            merge_for_ollama=args.merge_for_ollama,
        )
        print(f"Fine-tuning complete. Artifact saved to: {result_path}")
    except RuntimeError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
