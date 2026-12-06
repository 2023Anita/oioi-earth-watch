# -*- coding: utf-8 -*-
"""All UI strings, 16 languages. To add a language: append its code to LANGS, add one column to
every row in strings/*.py (and INFO_PLIST), add it to Config/Info.plist CFBundleLocalizations and
EarthWatchCore.AppLanguages.all, then run tools/build_strings.py."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from strings.ui_main import ROWS as A
from strings.ui_layers import ROWS as B
from strings.ui_cards import ROWS as C
from strings.ui_account import ROWS as D
from strings.ui_flights import ROWS as E
from strings.ui_b7 import ROWS as F, LOCATION_USAGE

LANGS = ["en", "zh-Hans", "zh-Hant", "ja", "ko", "de", "es", "fr", "it", "pt-BR", "ru", "tr", "id", "el", "ar", "he"]
RTL = {"ar", "he"}

T = {}
for part in (A, B, C, D, E, F):
    for k, v in part.items():
        if k in T:
            raise SystemExit(f"duplicate key {k}")
        T[k] = v

# App display name under the icon: only zh-Hans and ja are translated; everything else English.
INFO_PLIST = {
    "CFBundleDisplayName": {l: ("OiOi 地球瞭望" if l == "zh-Hans" else "OiOi 地球ウォッチ" if l == "ja" else "OiOi Earth Watch") for l in LANGS},
    "NSLocationWhenInUseUsageDescription": LOCATION_USAGE,
}
