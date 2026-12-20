#!/usr/bin/env python3
"""Self-test for GogglesModel.swift: parses the alias table out of the Swift file and
re-implements fromText / fromBytes exactly as written there (port of APK mod.goggleview.i)."""
import re, sys, pathlib

src = pathlib.Path(__file__).resolve().parent.parent / "GoggleViewR" / "GogglesModel.swift"
txt = src.read_text()
rows = [re.findall(r'"([^"]+)"', m) for m in re.findall(r'^\s*\[(".*")\],?\s*$', txt, re.M)]
assert len(rows) == 8, rows

def from_text(s):
    t = s.upper()
    for r in rows:
        for a in r[1:]:
            if a in t: return r[0]

def from_bytes(b):
    for p in range(len(b)):
        for r in rows:
            for a in r[1:]:
                ab = a.encode()
                if p + len(ab) <= len(b) and bytes(c - 32 if 97 <= c <= 122 else c for c in b[p:p+len(ab)]) == ab:
                    return r[0]

def check(got, want):
    if got != want: print("FAIL", got, "!=", want); sys.exit(1)

check(from_text("DJI Goggles 3"), "DJI Goggles 3")
check(from_text("DJI GOGGLES 3 ZV902"), "DJI Goggles 3")
check(from_text("DJI Goggles N3"), "DJI Goggles N3")
check(from_text("DJI Goggles Integra"), "DJI Goggles Integra")
check(from_text("DJI FPV Goggles V2"), "DJI FPV Goggles V2")
check(from_text("DJI GOGGLES"), None)
check(from_bytes(b"\x55\x10\x00zv902\x01\x02"), "DJI Goggles 3")
check(from_bytes(b"\x00\x01\x02"), None)
print("goggles model self-test OK")
