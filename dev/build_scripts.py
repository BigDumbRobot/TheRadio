#!/usr/bin/env python3
"""dev/scripts/*.txt -> the mod's Scripts.lua: the new DJ lines, as text only (the mod holds no audio).

usage: python3 dev/build_scripts.py
The .txt files use Last Hope Radio's own clip format (content/dj/*.txt there), so its creator can record them as they are.
"""
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE.parent / "Contents/mods/LastHopeRadioTrueMusic/42/media/lua/shared/LastHopeRadioTrueMusic/Scripts.lua"
CATS = {"knox", "ad", "ad_intro", "ad_react", "shoutout", "lore", "banter", "ham", "roof_report"}
KEYS = {"category", "voice", "tod", "days", "once", "arc", "step", "weight", "after"}
BRAND = re.compile(r"last hope radio|hundred point four|hometown one hundred", re.I)


def lua(v):
    if v is True:
        return "true"
    if isinstance(v, (int, float)):
        return str(v)
    if isinstance(v, list):
        return "{" + ", ".join(lua(x) for x in v) + "}"
    if isinstance(v, dict):
        return "{" + ", ".join(f"{k}={lua(x)}" for k, x in v.items()) + "}"
    assert v.isascii(), v
    return '"' + v.replace("\\", "\\\\").replace('"', '\\"') + '"'


def parse(path):
    clips, cur = [], None
    for n, ln in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if ln.startswith("@"):
            cur = {"id": ln[1:].strip(), "raw": {}, "text": [], "at": f"{path.name}:{n}"}
            clips.append(cur)
        elif ln.startswith("#:"):
            cur["raw"].update(kv.split("=", 1) for kv in ln[2:].split())
        elif ln.strip() and not ln.startswith("#"):
            cur["text"].append(ln.strip())
    return clips


def tags(c):
    r, t = c["raw"], {}
    if set(r) - KEYS or r.get("category") not in CATS:
        sys.exit(f"{c['at']}: bad tags {r}")
    for k in ("category", "voice", "arc", "after"):
        if k in r:
            t[k] = r[k]
    if "tod" in r:
        t["tod"] = r["tod"].split(",")
    if "days" in r:
        lo, hi = r["days"].split("-")
        t["days"] = {"min": int(lo), **({"max": int(hi)} if hi else {})}
    for k in ("step", "weight"):
        if k in r:
            t[k] = int(r[k])
    if "once" in r:
        t["once"] = True
    if BRAND.search(" ".join(c["text"])):
        t["brand"] = True
    return t


def main():
    clips = [c for p in sorted((HERE / "scripts").glob("*.txt")) for c in parse(p)]
    ids = [c["id"] for c in clips]
    if len(set(ids)) != len(ids):
        sys.exit("duplicate ids")
    out = ["-- The DJ lines this mod adds, as text. A line the creator of Last Hope Radio has recorded (same id in SRS_Catalog)",
           "-- keeps its recording; the rest show as subtitles over radio chatter. Made by dev/build_scripts.py.",
           'require "LastHopeRadio/SRS_Catalog"', "", "local add = {}"]
    for c in clips:
        t, lines, ms = tags(c), [], 400
        if t.get("after") and t["after"] not in ids and not t["after"].startswith("handoff_hal1_"):   # Last Hope Radio's own lines
            sys.exit(f"{c['at']}: after={t['after']} does not exist")
        for s in c["text"]:
            if re.search(r"[0-9]", s):
                sys.exit(f"{c['at']}: spell numbers out")
            lines.append({"ms": ms, "text": s})
            ms += 900 + 62 * len(s)                  # reading time
        out.append(f"add[{lua(c['id'])}] = " + lua({"id": c["id"], "kind": "dj", "ms": ms + 600, "tags": t, "lines": lines}))
    out += ["", "for id, clip in pairs(add) do", "    if not SRS_Catalog.clips[id] then SRS_Catalog.clips[id] = clip end", "end", "",
            "-- This one says the other stations went quiet. In the game they are on the air until mid July.",
            "local news = SRS_Catalog.clips.lore_news_01", "if news then news.tags.phase, news.tags.days = nil, { min = 13 } end", ""]
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text("\n".join(out), encoding="utf-8")
    print(len(clips), "lines ->", OUT.name)


if __name__ == "__main__":
    main()
