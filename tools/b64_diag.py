#!/usr/bin/env python3
"""CI helper: rebuild the distribution .p12 from the two base64 secret parts and verify it.

usage: b64_diag.py OUT_PATH EXPECTED_SHA256
Reads IOS_DIST_P12_A / IOS_DIST_P12_B from the environment. Prints only lengths, checksums and
positions (never the base64 content). If the decoded file does not match EXPECTED_SHA256, it tries
to undo a single stray run of up to 4 extra characters in either part (a copy/paste slip), and uses
the repaired value only when its checksum matches exactly.
"""
import base64
import binascii
import hashlib
import os
import re
import sys

out, expected = sys.argv[1], sys.argv[2].lower()


def clean(v):
    return re.sub(r"[^A-Za-z0-9+/=]", "", v)


def digest(b64):
    try:
        raw = base64.b64decode(b64, validate=True)
    except (binascii.Error, ValueError):
        return None, None
    return hashlib.sha256(raw).hexdigest(), raw


a, b = clean(os.getenv("IOS_DIST_P12_A", "")), clean(os.getenv("IOS_DIST_P12_B", ""))
print(f"part lengths: A={len(a)} B={len(b)}")
h, raw = digest(a + b)
print(f"decoded sha256: {h}")
if h != expected:
    found = None
    for which in ("A", "B"):
        part = a if which == "A" else b
        for n in range(1, 5):
            for i in range(len(part) - n + 1):
                fixed = part[:i] + part[i + n:]
                cand = fixed + b if which == "A" else a + fixed
                if len(cand) % 4:
                    continue
                hh, rr = digest(cand)
                if hh == expected:
                    found = (which, i, n, rr)
                    break
            if found:
                break
        if found:
            break
    if not found:
        sys.exit("::error::p12 secret does not match the expected checksum and could not be repaired; re-save IOS_DIST_P12_A/B")
    which, i, n, raw = found
    print(f"::warning::repaired IOS_DIST_P12_{which}: removed {n} stray character(s) at position {i}; please re-save that secret")
with open(out, "wb") as f:
    f.write(raw)
print(f"wrote {out} ({len(raw)} bytes), sha256 OK")
