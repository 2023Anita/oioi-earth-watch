#!/usr/bin/env python3
"""Collect every localisation key used by the app: literal L("…") / LF("…") calls in Swift, plus the
dynamic families built at runtime (layer ids, ship categories, …) listed in DYNAMIC below."""
import os, re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "EarthWatch")
PAT = re.compile(r'\bLF?\(\s*"([a-zA-Z0-9_.]+)"')
# Keys also travel as plain literals (ternaries, tuples, errorKey); match known namespaces.
NAMESPACES = ("a11y", "about", "app", "camera", "card", "chip", "common", "favorites", "flights", "geo", "hint", "home",
              "incident", "layer", "layers", "map", "naval", "nav", "news", "onboarding", "quake", "regions", "sat", "saved",
              "search", "settings", "ship", "status", "time", "toast")
LIT = re.compile(r'"((?:%s)\.[a-zA-Z0-9_.]*[a-zA-Z0-9_])"' % "|".join(NAMESPACES))

LAYERS = ["maritime", "sdk_sea", "sdk_naval", "satellites", "flights", "sdk_air", "earthquakes", "global_incidents",
          "live_news", "cctv", "cctv_previews", "day_night"]
DYNAMIC = (
    [f"layer.{l}.title" for l in LAYERS] + [f"layer.{l}.subtitle" for l in LAYERS]
    + [f"layers.group.{g}" for g in ["maritime", "airSpace", "events", "infrastructure"]]
    + [f"layers.filter.{f}" for f in ["all", "sea", "sky", "hazards"]]
    + [f"ship.type.{c}" for c in ["cargo", "tanker", "passenger", "fishing", "tug", "highSpeed", "pleasure",
                                  "sailing", "military", "lawEnforcement", "sar", "other"]]
    + [f"nav.{n}" for n in ["underway", "anchored", "notUnderCommand", "restricted", "constrained", "moored",
                            "aground", "fishing", "sailing"]]
    + [f"sat.group.{g}" for g in ["stations", "navigation", "weather", "starlink", "other"]]
    + [f"quake.alert.{a}" for a in ["green", "yellow", "orange", "red"]]
    + [f"incident.root.{r}" for r in ["diplomacy", "aid", "concession", "investigation", "dispute", "threat",
                                      "protest", "forcePosture", "reduceRelations", "coercion", "violence", "other"]]
    + [f"search.kind.{k}" for k in ["vessel", "satellite", "aircraft", "quake", "incident", "camera", "channel", "place"]]
    # QuickLayerChips: "chip.<layer>"; LayerHint.key (EarthWatchCore/Globe.swift)
    + [f"chip.{l}" for l in ["earthquakes", "flights", "satellites", "maritime", "cctv"]]
    + ["hint.ships.baltic", "hint.aircraft.zoomIn", "hint.cameras.zoomIn", "hint.satellites.unavailable", "hint.offline",
       "flights.notice.quotaOut", "flights.notice.rateLimited"]
)


def collect():
    keys = set(DYNAMIC)
    for d, _, files in os.walk(SRC):
        for f in files:
            if f.endswith(".swift"):
                text = open(os.path.join(d, f), encoding="utf-8").read()
                keys |= set(PAT.findall(text)) | set(LIT.findall(text))
    return keys


if __name__ == "__main__":
    for k in sorted(collect()):
        print(k)
