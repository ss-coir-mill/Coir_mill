"""
Multi-Remark Storage & Formatting Helpers (Module 9)
====================================================
Preserves historical remarks when multiple remarks are recorded on the same
invoice, payroll, advance, maintenance record, or ledger transaction.
"""

from typing import List, Optional


def split_remarks(raw: Optional[str]) -> List[str]:
    """Splits a stored remark string into distinct non-empty lines without bullet prefixes."""
    if not raw:
        return []
    lines: List[str] = []
    seen = set()
    for part in str(raw).replace("\r\n", "\n").replace("\r", "\n").split("\n"):
        cleaned = part.strip()
        while cleaned.startswith("• ") or cleaned.startswith("- "):
            cleaned = cleaned[2:].strip()
        if cleaned and cleaned.lower() not in seen:
            lines.append(cleaned)
            seen.add(cleaned.lower())
    return lines


def append_remark(existing: Optional[str], new_val: Optional[str]) -> Optional[str]:
    """
    Appends distinct lines from `new_val` onto `existing` preserving chronological order
    and preventing accidental duplicates or overwriting of previous remarks.
    """
    merged = split_remarks(existing)
    seen = {line.lower() for line in merged}
    for line in split_remarks(new_val):
        key = line.lower()
        if key not in seen:
            merged.append(line)
            seen.add(key)
    return "\n".join(merged) if merged else None
