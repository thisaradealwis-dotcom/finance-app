#!/usr/bin/env python3
"""Verify Android SEND intent filters for the manual Share-to-Finance workflow."""
from pathlib import Path
import re
import sys


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("usage: audit_email_share_manifest.py MERGED_MANIFEST")
    manifest = Path(sys.argv[1]).read_text(encoding="utf-8", errors="replace")
    filters = re.split(r"\n\s*E: intent-filter", manifest)[1:]
    required = ("text/plain", "text/html")
    for mime in required:
        if not any(
            "android.intent.action.SEND" in block
            and "android.intent.category.DEFAULT" in block
            and mime in block
            for block in filters
        ):
            raise SystemExit(f"Missing ACTION_SEND DEFAULT filter for {mime}")
    print("Share-to-Finance manifest filters verified: text/plain and text/html")


if __name__ == "__main__":
    main()
