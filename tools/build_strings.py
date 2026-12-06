#!/usr/bin/env python3
"""Generate Localizable.xcstrings + InfoPlist.xcstrings (source language en, 16 languages).
  python3 tools/build_strings.py          # write files
  python3 tools/build_strings.py --check  # CI: every key used in Swift is translated into every language,
                                          #     placeholders match, files are in sync; exit 1 otherwise
"""
import json, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from strings_table import T, LANGS, INFO_PLIST
from extract_keys import collect

APP = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(APP, "EarthWatch", "Resources")
PH = re.compile(r"%(?:\d+\$)?(?:lld|ld|d|@|f|\.\df)")


def placeholders(s):
    return sorted(PH.findall(s))


def unit(v):
    return {"stringUnit": {"state": "translated", "value": v}}


def catalog(keys):
    strings = {}
    for k in sorted(keys):
        strings[k] = {"extractionState": "manual",
                      "localizations": {lang: unit(T[k][i]) for i, lang in enumerate(LANGS)}}
    return {"sourceLanguage": "en", "strings": strings, "version": "1.0"}


def info_catalog():
    return {"sourceLanguage": "en", "version": "1.0",
            "strings": {k: {"extractionState": "manual", "localizations": {l: unit(v[l]) for l in LANGS}}
                        for k, v in INFO_PLIST.items()}}


def main():
    check = "--check" in sys.argv
    used = collect()
    problems = []
    missing = sorted(k for k in used if k not in T)
    if missing:
        problems.append("missing keys: " + ", ".join(missing))
    for k, row in T.items():
        if len(row) != len(LANGS):
            problems.append(f"{k}: {len(row)} columns, expected {len(LANGS)}")
            continue
        ref = placeholders(row[0])
        for lang, v in zip(LANGS, row):
            if not v.strip():
                problems.append(f"{k}[{lang}] empty")
            # positional placeholders may be reordered; compare the multiset of types
            norm = lambda p: sorted(re.sub(r"\d+\$", "", x) for x in p)
            if norm(placeholders(v)) != norm(ref):
                problems.append(f"{k}[{lang}] placeholders {placeholders(v)} != {ref}")
    unused = sorted(k for k in T if k not in used)
    if unused:
        print(f"(note: {len(unused)} table keys not referenced in Swift: {unused[:6]}…)")
    if problems:
        print("\n".join(problems))
        return 1
    outputs = {os.path.join(RES, "Localizable.xcstrings"): catalog(used & set(T)),
               os.path.join(RES, "InfoPlist.xcstrings"): info_catalog()}
    rc = 0
    for path, obj in outputs.items():
        text = json.dumps(obj, ensure_ascii=False, indent=2, sort_keys=True) + "\n"
        if check:
            old = open(path, encoding="utf-8").read() if os.path.exists(path) else ""
            if old != text:
                print(f"out of date: {os.path.relpath(path, APP)} (run tools/build_strings.py)")
                rc = 1
        else:
            open(path, "w", encoding="utf-8").write(text)
            print(f"wrote {os.path.relpath(path, APP)}: {len(obj['strings'])} keys × {len(LANGS)} languages")
    return rc


if __name__ == "__main__":
    sys.exit(main())
