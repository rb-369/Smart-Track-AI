# Smart-Track-AI — Qwen Personal Finance Fine-Tuning & Ollama Setup

This directory contains the ChatML dataset builder, 4-bit NF4 QLoRA training script, and Ollama `Modelfile` for `smart-track-qwen`.

---

## (a) Quickstart: Register `smart-track-qwen` in Local Ollama Immediately

You can run `smart-track-qwen` locally right away using `qwen2.5:3b` + the Smart-Track-AI `Modelfile` (no GPU fine-tuning required to get started):

```bash
cd services/ai/finetune
ollama pull qwen2.5:3b
ollama create smart-track-qwen -f Modelfile
```

Verify the model works:

```bash
ollama run smart-track-qwen "Categorize: Rs 485.00 debited via UPI to swiggy@icici"
```

Configure `services/ai/.env` to use it:

```env
LLM_PROVIDER=ollama
LLM_MODEL=smart-track-qwen
LLM_BASE_URL=http://localhost:11434
```

---

## (b) Full QLoRA Fine-Tuning on GPU & Importing GGUF into Ollama

### 1. Build the ChatML Dataset (`train.jsonl` / `val.jsonl`)

From `services/ai/`:

```bash
python -m finetune.build_dataset --output-dir finetune/data
```

To also include your own PII-scrubbed `completed` transactions from MongoDB:

```bash
python -m finetune.build_dataset \
  --output-dir finetune/data \
  --mongo-uri "mongodb://localhost:27017/smart_track_ai" \
  --user-id "<your-user-id>"
```

This generates `finetune/data/train.jsonl` and `finetune/data/val.jsonl` (default 90/10 deterministic split) covering:
- Indian bank SMS & UPI categorization (IOB, HDFC, SBI, ICICI, Axis, Kotak) in JSON mode
- Ambiguous P2M vs P2P UPI transfers
- Grounded spend Q&A citing exact transaction IDs & INR amounts
- Anomaly explanations and recurring subscription summaries

### 2. Run 4-bit NF4 QLoRA Fine-Tuning (CUDA GPU Required)

Install training dependencies in a CUDA GPU environment (e.g., Google Colab T4/L4/A10G or cloud GPU):

```bash
pip install torch transformers peft trl bitsandbytes datasets accelerate
```

Run training and merge the LoRA adapter into the base model for GGUF export:

```bash
python -m finetune.train_qwen_lora \
  --base-model Qwen/Qwen2.5-3B-Instruct \
  --train-file finetune/data/train.jsonl \
  --val-file finetune/data/val.jsonl \
  --output-dir finetune/outputs/smart-track-qwen-lora \
  --epochs 3 \
  --lora-r 16 \
  --merge-for-ollama
```

### 3. Convert Merged Model to GGUF & Import into Ollama

Using [`llama.cpp`](https://github.com/ggerganov/llama.cpp):

```bash
python /path/to/llama.cpp/convert_hf_to_gguf.py \
  finetune/outputs/smart-track-qwen-lora/merged \
  --outfile finetune/outputs/smart-track-qwen-f16.gguf \
  --outtype f16

/path/to/llama.cpp/build/bin/llama-quantize \
  finetune/outputs/smart-track-qwen-f16.gguf \
  finetune/outputs/smart-track-qwen-q4_k_m.gguf \
  Q4_K_M
```

Update `Modelfile` to point to the quantized GGUF:
1. Comment out `FROM qwen2.5:3b`
2. Uncomment `FROM ./outputs/smart-track-qwen-q4_k_m.gguf`

Then recreate the Ollama model:

```bash
cd services/ai/finetune
ollama create smart-track-qwen -f Modelfile
```
