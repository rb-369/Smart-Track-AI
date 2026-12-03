import re

# Order matters: match labeled account/card/ref patterns before generic phone patterns.
_ACCOUNT_PATTERN = re.compile(
    r"(?i)\b(a/c|acct|account(?:\s*(?:no\.?|number))?)\s*[:#-]?\s*[xX*\d]{4,18}\b"
)
_CARD_PATTERN = re.compile(
    r"(?i)\b((?:debit|credit)?\s*card(?:\s+(?:no\.?|number|ending(?:\s+in)?))?)\s*[:#-]?\s*[xX*\d]{4,16}\b"
)
_REF_PATTERN = re.compile(
    r"(?i)\b(ref(?:\s*(?:no\.?|id|#))?|utr(?:\s*(?:no\.?|id|#))?)\s*[:#-]?\s*[A-Za-z0-9]{6,24}\b"
)
_MASKED_UPI_PHONE_PATTERN = re.compile(
    r"\b\d{3,5}[xX*]{4,7}(?:[!@][A-Za-z0-9._-]+)?\b"
)
_INDIAN_PHONE_PATTERN = re.compile(
    r"(?<!\d)(?:\+91[\s-]?|91[\s-]?|0)?[6-9]\d{9}(?:[!@][A-Za-z0-9._-]+)?(?!\d)"
)


def scrub_pii(text: str) -> str:
    """Mask bank account numbers, card numbers, ref/UTR IDs, and Indian phone numbers."""
    if not text:
        return text

    scrubbed = _ACCOUNT_PATTERN.sub(r"\1 [ACCOUNT]", text)
    scrubbed = _CARD_PATTERN.sub(r"\1 [CARD]", scrubbed)
    scrubbed = _REF_PATTERN.sub(r"\1 [REF]", scrubbed)
    scrubbed = _MASKED_UPI_PHONE_PATTERN.sub("[PHONE]", scrubbed)
    scrubbed = _INDIAN_PHONE_PATTERN.sub("[PHONE]", scrubbed)
    return scrubbed
