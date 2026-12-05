"""Build ChatML JSONL datasets for Smart-Track-AI Qwen personal finance fine-tuning.

Generates train/val splits from curated Indian UPI / Bank SMS scenarios (IOB, HDFC,
SBI, ICICI), ambiguous P2M vs P2P transfers, grounded spend Q&A, anomaly explanations,
and subscription summaries. Optionally exports PII-scrubbed ``completed`` user
transactions from MongoDB.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import random
import sys
from typing import Any

# Allow running directly as `python finetune/build_dataset.py` from services/ai or repo root.
_AI_SERVICE_ROOT = Path(__file__).resolve().parent.parent
if str(_AI_SERVICE_ROOT) not in sys.path:
    sys.path.insert(0, str(_AI_SERVICE_ROOT))

from app.llm.scrubber import scrub_pii  # noqa: E402
from app.ml.categorizer import STANDARD_CATEGORIES  # noqa: E402

CATEGORIZER_SYSTEM_PROMPT = (
    "You are a financial transaction categorizer. "
    f"Classify the transaction into exactly one of: {', '.join(STANDARD_CATEGORIES)}. "
    'Respond strictly as JSON: {"category": "<category>", "confidence": <0.0-1.0>}.'
)

ASSISTANT_SYSTEM_PROMPT = (
    "You are the Smart-Track-AI Personal Finance Assistant specializing in Indian UPI, "
    "bank SMS alerts, and personal expense tracking. "
    "Answer concisely using INR amounts and cite only exact transaction IDs and figures "
    "present in the provided context. Never invent numbers or transaction IDs."
)


def _chatml(system_prompt: str, user_prompt: str, assistant_response: str) -> dict[str, Any]:
    """Construct a single ChatML training example."""
    return {
        "messages": [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user_prompt},
            {"role": "assistant", "content": assistant_response},
        ]
    }


def _cat_example(
    merchant_norm: str,
    merchant_raw: str,
    amount: float,
    direction: str,
    sms_or_note: str,
    category: str,
    confidence: float,
) -> dict[str, Any]:
    """Build a JSON-mode categorization ChatML example."""
    user_prompt = (
        f"Merchant (normalized): {merchant_norm}\n"
        f"Merchant (raw): {merchant_raw}\n"
        f"Amount: INR {amount:.2f}\n"
        f"Direction: {direction}\n"
        f"Alert/Note: {sms_or_note}"
    )
    assistant_json = json.dumps(
        {"category": category, "confidence": round(confidence, 2)},
        ensure_ascii=False,
    )
    return _chatml(CATEGORIZER_SYSTEM_PROMPT, user_prompt, assistant_json)


def build_curated_examples() -> list[dict[str, Any]]:
    """Return 64 curated, non-trivial Indian personal finance ChatML examples."""
    examples: list[dict[str, Any]] = []

    # 1. Indian Bank SMS & UPI Categorization (IOB, HDFC, SBI, ICICI, Axis, Kotak) — 24 examples
    sms_cases: list[tuple[str, str, float, str, str, str, float]] = [
        (
            "Swiggy",
            "SWIGGY*ORDER 8921",
            485.00,
            "debit",
            "IOB: Your A/c [ACCOUNT] debited for Rs.485.00 on 12-Oct-26 via UPI to swiggy@icici (Ref [REF]).",
            "Food & Dining",
            0.97,
        ),
        (
            "Zomato",
            "ZOMATO ONLINE",
            629.50,
            "debit",
            "HDFC Bank: Rs 629.50 debited from A/c [ACCOUNT] via VPA zomato@hdfcbank on 14-Oct-26.",
            "Food & Dining",
            0.97,
        ),
        (
            "Blinkit",
            "BLINKIT GROCERIES",
            342.00,
            "debit",
            "SBI: Dear Customer, A/c [ACCOUNT] debited by Rs 342.00 for UPI/DR/blinkit.pay@icici.",
            "Food & Dining",
            0.94,
        ),
        (
            "Zepto",
            "ZEPTO MARKETPLACE",
            218.00,
            "debit",
            "ICICI Bank Acct [ACCOUNT] debited for Rs 218.00 on 16-Oct-26; zepto@yesbank credited.",
            "Food & Dining",
            0.94,
        ),
        (
            "Third Wave Coffee",
            "THIRD WAVE COFFEE BLR",
            390.00,
            "debit",
            "HDFC Bank: Rs 390.00 spent on Card [CARD] at THIRD WAVE COFFEE IND on 18-Oct-26.",
            "Food & Dining",
            0.95,
        ),
        (
            "Uber India",
            "UBER INDIA SYSTEMS",
            274.00,
            "debit",
            "IOB: A/c [ACCOUNT] debited Rs.274.00 via UPI to uber.india@axisbank (Ref [REF]).",
            "Transport",
            0.96,
        ),
        (
            "IRCTC",
            "IRCTC ETICKETING",
            1485.00,
            "debit",
            "SBI: Rs 1485.00 debited from A/c [ACCOUNT] via UPI to irctc.rail@sbi on 09-Oct-26.",
            "Transport",
            0.98,
        ),
        (
            "Namma Metro",
            "BMRCL NAMMA METRO",
            60.00,
            "debit",
            "ICICI Bank: Rs 60.00 debited from Acct [ACCOUNT] for UPI to bmrcl.qr@icici.",
            "Transport",
            0.96,
        ),
        (
            "IndianOil Petrol",
            "IOCL SRI VENKATESWARA",
            1500.00,
            "debit",
            "Axis Bank: INR 1,500.00 debited on Card [CARD] at IOCL FUEL STN on 11-Oct-26.",
            "Transport",
            0.95,
        ),
        (
            "BESCOM",
            "BESCOM BILLPAY",
            1840.00,
            "debit",
            "HDFC Bank: Rs 1840.00 debited from A/c [ACCOUNT] towards BBPS BESCOM Electricity Bill.",
            "Utilities",
            0.98,
        ),
        (
            "JioFiber",
            "RELIANCE JIOFIBER",
            999.00,
            "debit",
            "SBI: A/c [ACCOUNT] debited by Rs 999.00 on 05-Oct-26 for UPI/jiofiber@jio.",
            "Utilities",
            0.96,
        ),
        (
            "Airtel Postpaid",
            "BHARTI AIRTEL LTD",
            706.82,
            "debit",
            "IOB: Rs.706.82 debited from A/c [ACCOUNT] via AutoPay to airtel.bbps@hdfcbank.",
            "Utilities",
            0.96,
        ),
        (
            "Amazon India",
            "AMAZON PAY INDIA",
            2499.00,
            "debit",
            "ICICI Bank: Acct [ACCOUNT] debited Rs 2499.00 for UPI/amazonpay@apl on 19-Oct-26.",
            "Shopping",
            0.94,
        ),
        (
            "Flipkart",
            "FLIPKART INTERNET",
            1899.00,
            "debit",
            "HDFC Bank: Rs 1899.00 debited via UPI to flipkart@axisbank (Ref [REF]).",
            "Shopping",
            0.95,
        ),
        (
            "Myntra",
            "MYNTRA DESIGNS",
            1349.00,
            "debit",
            "Kotak Bank: Rs 1349.00 debited from A/c [ACCOUNT] via UPI to myntra@okicici.",
            "Shopping",
            0.95,
        ),
        (
            "Netflix",
            "NETFLIX ENTERTAINMENT",
            649.00,
            "debit",
            "HDFC Bank: SI/Auto-debit of Rs 649.00 on Card [CARD] for NETFLIX.COM on 01-Oct-26.",
            "Subscriptions",
            0.98,
        ),
        (
            "Spotify",
            "SPOTIFY INDIA",
            119.00,
            "debit",
            "ICICI Bank: Rs 119.00 debited via UPI Autopay to spotify.si@icici on 03-Oct-26.",
            "Subscriptions",
            0.98,
        ),
        (
            "Disney+ Hotstar",
            "NOVI DIGITAL HOTSTAR",
            299.00,
            "debit",
            "SBI: Rs 299.00 debited from A/c [ACCOUNT] via UPI Mandate to hotstar@hdfcbank.",
            "Subscriptions",
            0.96,
        ),
        (
            "Apollo Pharmacy",
            "APOLLO PHARMACY 114",
            568.00,
            "debit",
            "IOB: Your A/c [ACCOUNT] debited for Rs.568.00 at APOLLO PHARMACY via UPI.",
            "Healthcare",
            0.97,
        ),
        (
            "1mg",
            "TATA 1MG HEALTHCARE",
            892.00,
            "debit",
            "HDFC Bank: Rs 892.00 debited from A/c [ACCOUNT] for UPI to tata1mg@okaxis.",
            "Healthcare",
            0.96,
        ),
        (
            "BookMyShow",
            "BIGTREE BOOKMYSHOW",
            740.00,
            "debit",
            "ICICI Bank: Rs 740.00 debited on Acct [ACCOUNT] for UPI to bookmyshow@hdfcbank.",
            "Entertainment",
            0.96,
        ),
        (
            "PVR INOX",
            "PVR INOX LIMITED",
            920.00,
            "debit",
            "SBI: Rs 920.00 spent on Card [CARD] at PVR CINEMAS KORAMANGALA on 20-Oct-26.",
            "Entertainment",
            0.96,
        ),
        (
            "Acme Tech Pvt Ltd",
            "NEFT CR-ACME TECH",
            85000.00,
            "credit",
            "HDFC Bank: A/c [ACCOUNT] credited with Rs 85,000.00 on 01-Oct-26 via NEFT SALARY.",
            "Income",
            0.99,
        ),
        (
            "Amazon Refund",
            "AMZN REFUND",
            1299.00,
            "credit",
            "IOB: Your A/c [ACCOUNT] is credited with Rs.1299.00 on 22-Oct-26 towards Amazon Refund.",
            "Income",
            0.95,
        ),
    ]
    for case in sms_cases:
        examples.append(_cat_example(*case))

    # 2. Ambiguous P2M vs P2P Transfers — 14 examples
    ambiguous_cases: list[tuple[str, str, float, str, str, str, float]] = [
        (
            "Sri Ganesh Kirana",
            "RAMESH KUMAR",
            245.00,
            "debit",
            "IOB: Rs.245.00 debited via UPI to [PHONE] (Paytm QR Sri Ganesh Kirana Store).",
            "Food & Dining",
            0.88,
        ),
        (
            "Rahul Sharma",
            "RAHUL SHARMA",
            650.00,
            "debit",
            "HDFC Bank: Rs 650.00 debited via UPI to rahul.sharma@okhdfcbank Note: Dinner split.",
            "Transfer",
            0.91,
        ),
        (
            "Suresh Chai Tapri",
            "SURESH YADAV",
            40.00,
            "debit",
            "SBI: Rs 40.00 debited via UPI to suresh.tea@oksbi (Merchant QR: Tea & Snacks).",
            "Food & Dining",
            0.86,
        ),
        (
            "Ananya Verma",
            "ANANYA VERMA",
            1200.00,
            "debit",
            "ICICI Bank: Rs 1200.00 debited via UPI to ananya.verma@ybl Note: Movie tickets share.",
            "Transfer",
            0.89,
        ),
        (
            "Raju Auto",
            "RAJU N",
            130.00,
            "debit",
            "HDFC Bank: Rs 130.00 debited via UPI to bharatpe.904112@icici (Auto rickshaw fare).",
            "Transport",
            0.89,
        ),
        (
            "Vikram Singh",
            "VIKRAM SINGH",
            3500.00,
            "debit",
            "IOB: Rs.3500.00 debited via UPI to vikram.s@okicici Note: Goa trip shared cab.",
            "Transfer",
            0.87,
        ),
        (
            "Sri Balaji Medicals",
            "MANJUNATH S",
            315.00,
            "debit",
            "SBI: Rs 315.00 debited via UPI to paytmqr28100505@paytm (Sri Balaji Medicals).",
            "Healthcare",
            0.90,
        ),
        (
            "Kaveri Fresh Veg",
            "LAKSHMI DEVI",
            180.00,
            "debit",
            "ICICI Bank: Rs 180.00 debited via UPI to [PHONE] Note: Fresh vegetables & fruits.",
            "Food & Dining",
            0.85,
        ),
        (
            "Arjun Nair",
            "ARJUN NAIR",
            18000.00,
            "debit",
            "HDFC Bank: Rs 18000.00 debited via UPI to arjun.nair@okaxis Note: Flat 402 Oct rent.",
            "Transfer",
            0.92,
        ),
        (
            "Dr Mehta Clinic",
            "DR RAJESH MEHTA",
            700.00,
            "debit",
            "Axis Bank: Rs 700.00 debited via UPI to dr.mehta.clinic@hdfcbank Note: Consultation.",
            "Healthcare",
            0.93,
        ),
        (
            "Priya Menon",
            "PRIYA MENON",
            500.00,
            "credit",
            "SBI: Rs 500.00 credited via UPI from priya.menon@okicici Note: Returning lunch money.",
            "Transfer",
            0.88,
        ),
        (
            "Udupi Upahar",
            "UDUPI UPAHAR DARSHINI",
            155.00,
            "debit",
            "IOB: Rs.155.00 debited via UPI to q55812901@ybl (Udupi Upahar Breakfast).",
            "Food & Dining",
            0.93,
        ),
        (
            "City Laundry",
            "MOHAN LAL",
            220.00,
            "debit",
            "HDFC Bank: Rs 220.00 debited via UPI to [PHONE] Note: Ironing & dry clean.",
            "Utilities",
            0.82,
        ),
        (
            "Unknown Merchant",
            "UPI/429811203948",
            450.00,
            "debit",
            "SBI: Rs 450.00 debited from A/c [ACCOUNT] via UPI/429811203948 without merchant label.",
            "Uncategorized",
            0.78,
        ),
    ]
    for case in ambiguous_cases:
        examples.append(_cat_example(*case))

    # 3. Grounded Spend Q&A (citing exact transaction IDs & INR amounts) — 12 examples
    qa_cases: list[tuple[str, str]] = [
        (
            (
                "Question: How much did I spend on Food & Dining in October 2026?\n"
                "Aggregates: {\"totalSpend\": 1894.50, \"categoryBreakdown\": {\"Food & Dining\": 1894.50}, \"txCount\": 4}\n"
                "Transactions:\n"
                "- [tx_oct_01] 2026-10-04 | Swiggy | INR 485.00 | debit | Food & Dining\n"
                "- [tx_oct_05] 2026-10-09 | Zomato | INR 629.50 | debit | Food & Dining\n"
                "- [tx_oct_11] 2026-10-15 | Blinkit | INR 390.00 | debit | Food & Dining\n"
                "- [tx_oct_18] 2026-10-22 | Third Wave Coffee | INR 390.00 | debit | Food & Dining"
            ),
            (
                "You spent INR 1,894.50 on Food & Dining across 4 transactions in October 2026:\n"
                "- Swiggy: INR 485.00 (`tx_oct_01`)\n"
                "- Zomato: INR 629.50 (`tx_oct_05`)\n"
                "- Blinkit: INR 390.00 (`tx_oct_11`)\n"
                "- Third Wave Coffee: INR 390.00 (`tx_oct_18`)"
            ),
        ),
        (
            (
                "Question: What were my Transport expenses this month?\n"
                "Aggregates: {\"totalSpend\": 1819.00, \"categoryBreakdown\": {\"Transport\": 1819.00}, \"txCount\": 3}\n"
                "Transactions:\n"
                "- [tx_tr_01] 2026-10-02 | Uber India | INR 274.00 | debit | Transport\n"
                "- [tx_tr_02] 2026-10-09 | IRCTC | INR 1485.00 | debit | Transport\n"
                "- [tx_tr_03] 2026-10-14 | Namma Metro | INR 60.00 | debit | Transport"
            ),
            (
                "Your Transport spend totaled INR 1,819.00 across 3 transactions:\n"
                "- IRCTC: INR 1,485.00 (`tx_tr_02`)\n"
                "- Uber India: INR 274.00 (`tx_tr_01`)\n"
                "- Namma Metro: INR 60.00 (`tx_tr_03`)"
            ),
        ),
        (
            (
                "Question: How much did I spend on Swiggy in September 2026?\n"
                "Aggregates: {\"totalSpend\": 0.0, \"categoryBreakdown\": {}, \"txCount\": 0}\n"
                "Transactions: (none found for September 2026)"
            ),
            (
                "There are no recorded transactions for September 2026 in the provided data, "
                "so your Swiggy spend for that period cannot be determined from these records."
            ),
        ),
        (
            (
                "Question: Compare my Utilities and Shopping spend for October 2026.\n"
                "Aggregates: {\"totalSpend\": 6243.82, \"categoryBreakdown\": {\"Utilities\": 2839.00, \"Shopping\": 3404.82}}\n"
                "Transactions:\n"
                "- [tx_ut_01] 2026-10-05 | BESCOM | INR 1840.00 | debit | Utilities\n"
                "- [tx_ut_02] 2026-10-06 | JioFiber | INR 999.00 | debit | Utilities\n"
                "- [tx_sh_01] 2026-10-12 | Amazon India | INR 2055.82 | debit | Shopping\n"
                "- [tx_sh_02] 2026-10-19 | Myntra | INR 1349.00 | debit | Shopping"
            ),
            (
                "In October 2026, Shopping (INR 3,404.82) exceeded Utilities (INR 2,839.00) by INR 565.82:\n"
                "- Shopping: Amazon India INR 2,055.82 (`tx_sh_01`) and Myntra INR 1,349.00 (`tx_sh_02`).\n"
                "- Utilities: BESCOM INR 1,840.00 (`tx_ut_01`) and JioFiber INR 999.00 (`tx_ut_02`)."
            ),
        ),
        (
            (
                "Question: Did I receive any refunds or income recently?\n"
                "Aggregates: {\"totalIncome\": 86299.00, \"txCount\": 2}\n"
                "Transactions:\n"
                "- [tx_inc_01] 2026-10-01 | Acme Tech Pvt Ltd | INR 85000.00 | credit | Income\n"
                "- [tx_inc_02] 2026-10-22 | Amazon Refund | INR 1299.00 | credit | Income"
            ),
            (
                "You received INR 86,299.00 in total credits across 2 transactions:\n"
                "- Acme Tech Pvt Ltd (Salary): INR 85,000.00 (`tx_inc_01`)\n"
                "- Amazon Refund: INR 1,299.00 (`tx_inc_02`)"
            ),
        ),
        (
            (
                "Question: What was my single largest expense this week?\n"
                "Aggregates: {\"totalSpend\": 20369.00, \"txCount\": 3}\n"
                "Transactions:\n"
                "- [tx_wk_01] 2026-10-20 | Arjun Nair | INR 18000.00 | debit | Transfer\n"
                "- [tx_wk_02] 2026-10-21 | IndianOil Petrol | INR 1500.00 | debit | Transport\n"
                "- [tx_wk_03] 2026-10-22 | Apollo Pharmacy | INR 869.00 | debit | Healthcare"
            ),
            (
                "Your largest expense this week was INR 18,000.00 to Arjun Nair (`tx_wk_01`, Transfer), "
                "followed by IndianOil Petrol at INR 1,500.00 (`tx_wk_02`) and Apollo Pharmacy at INR 869.00 (`tx_wk_03`)."
            ),
        ),
        (
            (
                "Question: How much did I spend on Healthcare?\n"
                "Aggregates: {\"totalSpend\": 1460.00, \"categoryBreakdown\": {\"Healthcare\": 1460.00}}\n"
                "Transactions:\n"
                "- [tx_hc_01] 2026-10-08 | Apollo Pharmacy | INR 568.00 | debit | Healthcare\n"
                "- [tx_hc_02] 2026-10-17 | 1mg | INR 892.00 | debit | Healthcare"
            ),
            (
                "You spent INR 1,460.00 on Healthcare: INR 568.00 at Apollo Pharmacy (`tx_hc_01`) "
                "and INR 892.00 at 1mg (`tx_hc_02`)."
            ),
        ),
        (
            (
                "Question: Summarize my Entertainment spending.\n"
                "Aggregates: {\"totalSpend\": 1660.00, \"categoryBreakdown\": {\"Entertainment\": 1660.00}}\n"
                "Transactions:\n"
                "- [tx_ent_01] 2026-10-13 | BookMyShow | INR 740.00 | debit | Entertainment\n"
                "- [tx_ent_02] 2026-10-20 | PVR INOX | INR 920.00 | debit | Entertainment"
            ),
            (
                "Your Entertainment spend is INR 1,660.00 across 2 transactions: "
                "BookMyShow for INR 740.00 (`tx_ent_01`) and PVR INOX for INR 920.00 (`tx_ent_02`)."
            ),
        ),
        (
            (
                "Question: What is my month-over-month spending change?\n"
                "Aggregates: {\"currentMonthSpend\": 14200.00, \"previousMonthSpend\": 11800.00, \"momDelta\": 2400.00, \"momPercent\": 20.34}\n"
                "Transactions:\n"
                "- [tx_mom_01] 2026-10-15 | Flipkart | INR 3899.00 | debit | Shopping\n"
                "- [tx_mom_02] 2026-10-18 | BESCOM | INR 2150.00 | debit | Utilities"
            ),
            (
                "Your spending increased by INR 2,400.00 (+20.34%) month-over-month, rising from "
                "INR 11,800.00 last month to INR 14,200.00 this month. Notable drivers include "
                "Flipkart at INR 3,899.00 (`tx_mom_01`) and BESCOM at INR 2,150.00 (`tx_mom_02`)."
            ),
        ),
        (
            (
                "Question: Did I have any cash withdrawals or ATM fees in the retrieved records?\n"
                "Aggregates: {\"totalSpend\": 910.00, \"txCount\": 2}\n"
                "Transactions:\n"
                "- [tx_misc_01] 2026-10-10 | Blinkit | INR 342.00 | debit | Food & Dining\n"
                "- [tx_misc_02] 2026-10-11 | Apollo Pharmacy | INR 568.00 | debit | Healthcare"
            ),
            (
                "No cash withdrawals or ATM fees appear in the provided records. "
                "The only listed debits are Blinkit for INR 342.00 (`tx_misc_01`) and Apollo Pharmacy for INR 568.00 (`tx_misc_02`)."
            ),
        ),
        (
            (
                "Question: How much did I pay to local kirana and small UPI vendors?\n"
                "Aggregates: {\"totalSpend\": 465.00, \"txCount\": 3}\n"
                "Transactions:\n"
                "- [tx_kir_01] 2026-10-03 | Sri Ganesh Kirana | INR 245.00 | debit | Food & Dining\n"
                "- [tx_kir_02] 2026-10-07 | Suresh Chai Tapri | INR 40.00 | debit | Food & Dining\n"
                "- [tx_kir_03] 2026-10-12 | Kaveri Fresh Veg | INR 180.00 | debit | Food & Dining"
            ),
            (
                "You paid INR 465.00 across 3 local UPI vendors:\n"
                "- Sri Ganesh Kirana: INR 245.00 (`tx_kir_01`)\n"
                "- Kaveri Fresh Veg: INR 180.00 (`tx_kir_03`)\n"
                "- Suresh Chai Tapri: INR 40.00 (`tx_kir_02`)"
            ),
        ),
        (
            (
                "Question: What is my net cashflow (income minus expenses) for October 2026?\n"
                "Aggregates: {\"totalIncome\": 85000.00, \"totalSpend\": 28450.00, \"netCashflow\": 56550.00}\n"
                "Transactions:\n"
                "- [tx_cf_01] 2026-10-01 | Acme Tech Pvt Ltd | INR 85000.00 | credit | Income\n"
                "- [tx_cf_02] 2026-10-02 | Arjun Nair | INR 18000.00 | debit | Transfer"
            ),
            (
                "Your net cashflow for October 2026 is +INR 56,550.00 (INR 85,000.00 income from `tx_cf_01` "
                "minus INR 28,450.00 total expenses, including the INR 18,000.00 transfer `tx_cf_02`)."
            ),
        ),
    ]
    for q, a in qa_cases:
        examples.append(_chatml(ASSISTANT_SYSTEM_PROMPT, q, a))

    # 4. Anomaly Explanations — 8 examples
    anomaly_cases: list[tuple[str, str]] = [
        (
            (
                "Explain this flagged anomaly:\n"
                "Transaction: [tx_anom_01] 2026-10-19 | Mainland China | INR 4850.00 | Food & Dining\n"
                "Baseline: Usual Food & Dining spend median is INR 420.00 (11.5x higher)."
            ),
            (
                "Transaction `tx_anom_01` (INR 4,850.00 at Mainland China) was flagged because it is "
                "11.5x higher than your usual Food & Dining median of INR 420.00."
            ),
        ),
        (
            (
                "Explain this flagged anomaly:\n"
                "Transaction: [tx_anom_02] 2026-10-21 | Croma Retail | INR 24990.00 | Shopping\n"
                "Baseline: Usual Shopping transaction is INR 1650.00; occurred at 23:42 IST."
            ),
            (
                "Transaction `tx_anom_02` (INR 24,990.00 at Croma Retail) is unusual both in amount "
                "(significantly above your typical INR 1,650.00 Shopping spend) and timing (23:42 IST)."
            ),
        ),
        (
            (
                "Explain this flagged anomaly:\n"
                "Transaction: [tx_anom_03] 2026-10-14 | BESCOM | INR 5420.00 | Utilities\n"
                "Baseline: Previous 3-month BESCOM average is INR 1810.00 (3.0x higher)."
            ),
            (
                "Your BESCOM payment `tx_anom_03` of INR 5,420.00 is 3.0x higher than your 3-month "
                "average of INR 1,810.00, suggesting higher seasonal usage or pending arrears."
            ),
        ),
        (
            (
                "Explain this flagged anomaly:\n"
                "Transaction: [tx_anom_04] 2026-10-18 | Uber Intercity | INR 3850.00 | Transport\n"
                "Baseline: Usual Transport ride is INR 240.00 (16.0x higher)."
            ),
            (
                "Transaction `tx_anom_04` (INR 3,850.00 at Uber Intercity) was flagged because it is "
                "16.0x higher than your typical INR 240.00 Transport spend."
            ),
        ),
        (
            (
                "Explain this flagged anomaly:\n"
                "Transaction: [tx_anom_05] 2026-10-11 | Swiggy | INR 485.00 | Food & Dining\n"
                "Related: [tx_anom_05_dup] 2026-10-11 | Swiggy | INR 485.00 (2 minutes apart)"
            ),
            (
                "Transaction `tx_anom_05` (INR 485.00 at Swiggy) matches `tx_anom_05_dup` for the exact "
                "same amount of INR 485.00 within 2 minutes, which may indicate a duplicate charge."
            ),
        ),
        (
            (
                "Explain this flagged anomaly:\n"
                "Transaction: [tx_anom_06] 2026-10-23 | Manipal Hospital | INR 12500.00 | Healthcare\n"
                "Baseline: Usual Healthcare spend is INR 650.00."
            ),
            (
                "Transaction `tx_anom_06` (INR 12,500.00 at Manipal Hospital) was flagged because it "
                "far exceeds your typical Healthcare spend of INR 650.00."
            ),
        ),
        (
            (
                "Explain this flagged anomaly:\n"
                "Transaction: [tx_anom_07] 2026-10-16 | Unknown UPI | INR 9999.00 | Uncategorized\n"
                "Baseline: First-time recipient at 02:15 IST."
            ),
            (
                "Transaction `tx_anom_07` (INR 9,999.00 to Unknown UPI) was flagged due to a high-value "
                "transfer to a first-time recipient at an unusual hour (02:15 IST)."
            ),
        ),
        (
            (
                "Explain this flagged anomaly:\n"
                "Transaction: [tx_anom_08] 2026-10-25 | BookMyShow | INR 4200.00 | Entertainment\n"
                "Baseline: Usual Entertainment spend is INR 750.00 (5.6x higher)."
            ),
            (
                "Transaction `tx_anom_08` (INR 4,200.00 at BookMyShow) is 5.6x higher than your usual "
                "Entertainment spend of INR 750.00, likely reflecting group tickets or a live event."
            ),
        ),
    ]
    for q, a in anomaly_cases:
        examples.append(_chatml(ASSISTANT_SYSTEM_PROMPT, q, a))

    # 5. Subscription Summaries — 6 examples
    subscription_cases: list[tuple[str, str]] = [
        (
            (
                "Summarize my active recurring subscriptions:\n"
                "Subscriptions:\n"
                "- Netflix | INR 649.00 | monthly | last: [tx_sub_01]\n"
                "- Spotify | INR 119.00 | monthly | last: [tx_sub_02]\n"
                "- Disney+ Hotstar | INR 299.00 | monthly | last: [tx_sub_03]"
            ),
            (
                "You have 3 active monthly subscriptions totaling INR 1,067.00/month:\n"
                "- Netflix: INR 649.00 (`tx_sub_01`)\n"
                "- Disney+ Hotstar: INR 299.00 (`tx_sub_03`)\n"
                "- Spotify: INR 119.00 (`tx_sub_02`)"
            ),
        ),
        (
            (
                "Which subscriptions renewed this week and for how much?\n"
                "Subscriptions:\n"
                "- YouTube Premium | INR 149.00 | monthly | last: [tx_sub_04] on 2026-10-20\n"
                "- JioFiber | INR 999.00 | monthly | last: [tx_sub_05] on 2026-10-21"
            ),
            (
                "Two subscriptions renewed this week for a combined INR 1,148.00: "
                "YouTube Premium at INR 149.00 (`tx_sub_04`) and JioFiber at INR 999.00 (`tx_sub_05`)."
            ),
        ),
        (
            (
                "Do I have any weekly recurring charges?\n"
                "Subscriptions:\n"
                "- Urban Company Cleaning | INR 499.00 | weekly | last: [tx_sub_06]\n"
                "- Netflix | INR 649.00 | monthly | last: [tx_sub_01]"
            ),
            (
                "Yes, you have 1 weekly recurring charge: Urban Company Cleaning at INR 499.00/week "
                "(`tx_sub_06`). Netflix (`tx_sub_01`, INR 649.00) is billed monthly."
            ),
        ),
        (
            (
                "Did any of my subscription prices change?\n"
                "Subscriptions:\n"
                "- Spotify | current: INR 119.00 ([tx_sub_02]) | previous: INR 119.00\n"
                "- Netflix | current: INR 649.00 ([tx_sub_07]) | previous: INR 499.00"
            ),
            (
                "Netflix increased by INR 150.00 from INR 499.00 to INR 649.00 (`tx_sub_07`). "
                "Spotify remained unchanged at INR 119.00 (`tx_sub_02`)."
            ),
        ),
        (
            (
                "What is my projected annual cost for current monthly OTT subscriptions?\n"
                "Subscriptions:\n"
                "- Netflix | INR 649.00 | monthly | [tx_sub_01]\n"
                "- Disney+ Hotstar | INR 299.00 | monthly | [tx_sub_03]\n"
                "- Amazon Prime | INR 299.00 | monthly | [tx_sub_08]"
            ),
            (
                "Your 3 monthly OTT subscriptions cost INR 1,247.00/month "
                "(Netflix INR 649.00 `tx_sub_01`, Disney+ Hotstar INR 299.00 `tx_sub_03`, Amazon Prime INR 299.00 `tx_sub_08`), "
                "which projects to INR 14,964.00/year."
            ),
        ),
        (
            (
                "List my active subscriptions. Any inactive ones?\n"
                "Subscriptions:\n"
                "- Spotify | INR 119.00 | monthly | status: active | [tx_sub_02]\n"
                "- Cult.fit | INR 1499.00 | monthly | status: cancelled | [tx_sub_09]"
            ),
            (
                "Active: Spotify at INR 119.00/month (`tx_sub_02`). "
                "Inactive/Cancelled: Cult.fit at INR 1,499.00/month (`tx_sub_09`)."
            ),
        ),
    ]
    for q, a in subscription_cases:
        examples.append(_chatml(ASSISTANT_SYSTEM_PROMPT, q, a))

    return examples


def tx_to_chatml_example(tx: dict[str, Any]) -> dict[str, Any]:
    """Convert a MongoDB transaction document into a PII-scrubbed ChatML categorization example."""
    merchant_norm = scrub_pii(str(tx.get("merchantNormalized") or tx.get("merchant") or "Unknown")).strip()
    merchant_raw = scrub_pii(str(tx.get("merchantRaw") or merchant_norm)).strip()
    amount = float(tx.get("amount") or 0.0)
    direction = str(tx.get("direction") or "debit").strip().lower()
    raw_msg = scrub_pii(str(tx.get("rawMessage") or tx.get("description") or "")).strip()
    category = str(tx.get("category") or "Uncategorized").strip()
    if category not in STANDARD_CATEGORIES:
        category = "Uncategorized"
    confidence = float(tx.get("categoryConfidence") or 0.95)
    confidence = max(0.0, min(1.0, confidence))

    return _cat_example(
        merchant_norm=merchant_norm,
        merchant_raw=merchant_raw,
        amount=amount,
        direction=direction,
        sms_or_note=raw_msg or merchant_raw,
        category=category,
        confidence=confidence,
    )


def export_mongo_examples(
    mongo_uri: str,
    user_id: str,
    db_name: str | None = None,
    collection_name: str = "transactions",
    client: Any | None = None,
) -> list[dict[str, Any]]:
    """Export ``completed`` transactions for ``user_id`` from MongoDB with PII scrubbing."""
    owns_client = client is None
    if client is None:
        from pymongo import MongoClient

        client = MongoClient(mongo_uri)

    try:
        from bson import ObjectId

        user_filter: Any = (
            {"$in": [ObjectId(user_id), user_id]}
            if ObjectId.is_valid(user_id)
            else user_id
        )
        db = client[db_name] if db_name else client.get_default_database()
        collection = db[collection_name]
        cursor = collection.find({"userId": user_filter, "status": "completed"})
        return [tx_to_chatml_example(tx) for tx in cursor]
    finally:
        if owns_client:
            client.close()


def split_examples(
    examples: list[dict[str, Any]],
    val_ratio: float = 0.1,
    seed: int = 42,
) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    """Deterministically shuffle and split examples into train and validation lists."""
    if not 0.0 < val_ratio < 1.0:
        raise ValueError("val_ratio must be strictly between 0 and 1.")
    if len(examples) < 2:
        return list(examples), []

    shuffled = list(examples)
    rng = random.Random(seed)
    rng.shuffle(shuffled)

    val_count = max(1, int(round(len(shuffled) * val_ratio)))
    val_count = min(val_count, len(shuffled) - 1)
    val_examples = shuffled[:val_count]
    train_examples = shuffled[val_count:]
    return train_examples, val_examples


def write_jsonl(path: Path, examples: list[dict[str, Any]]) -> None:
    """Write ChatML examples to a UTF-8 JSONL file."""
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="\n") as f:
        for item in examples:
            f.write(json.dumps(item, ensure_ascii=False) + "\n")


def build_dataset(
    output_dir: str | Path,
    val_ratio: float = 0.1,
    seed: int = 42,
    mongo_uri: str | None = None,
    user_id: str | None = None,
    db_name: str | None = None,
    mongo_client: Any | None = None,
) -> dict[str, Any]:
    """Build train.jsonl and val.jsonl in ``output_dir`` and return dataset summary metadata."""
    if bool(mongo_uri) != bool(user_id):
        raise ValueError("Both --mongo-uri and --user-id must be provided together.")

    examples = build_curated_examples()
    mongo_count = 0
    if mongo_uri and user_id:
        mongo_examples = export_mongo_examples(
            mongo_uri=mongo_uri,
            user_id=user_id,
            db_name=db_name,
            client=mongo_client,
        )
        mongo_count = len(mongo_examples)
        examples.extend(mongo_examples)

    train_examples, val_examples = split_examples(examples, val_ratio=val_ratio, seed=seed)

    out_path = Path(output_dir)
    train_path = out_path / "train.jsonl"
    val_path = out_path / "val.jsonl"
    write_jsonl(train_path, train_examples)
    write_jsonl(val_path, val_examples)

    return {
        "total": len(examples),
        "train_count": len(train_examples),
        "val_count": len(val_examples),
        "mongo_count": mongo_count,
        "train_path": str(train_path),
        "val_path": str(val_path),
    }


def _parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Build ChatML JSONL train/val datasets for Smart-Track-AI Qwen fine-tuning."
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=Path(__file__).resolve().parent / "data",
        help="Directory to write train.jsonl and val.jsonl (default: finetune/data).",
    )
    parser.add_argument(
        "--val-ratio",
        type=float,
        default=0.1,
        help="Validation split ratio (default: 0.1).",
    )
    parser.add_argument(
        "--seed",
        type=int,
        default=42,
        help="Deterministic random seed for train/val split (default: 42).",
    )
    parser.add_argument(
        "--mongo-uri",
        type=str,
        default=None,
        help="Optional MongoDB URI to export completed user transactions.",
    )
    parser.add_argument(
        "--user-id",
        type=str,
        default=None,
        help="User ID to filter MongoDB completed transactions (required with --mongo-uri).",
    )
    parser.add_argument(
        "--db-name",
        type=str,
        default=None,
        help="Optional MongoDB database name override.",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> None:
    """CLI entrypoint for building ChatML fine-tuning datasets."""
    args = _parse_args(argv)
    summary = build_dataset(
        output_dir=args.output_dir,
        val_ratio=args.val_ratio,
        seed=args.seed,
        mongo_uri=args.mongo_uri,
        user_id=args.user_id,
        db_name=args.db_name,
    )
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
