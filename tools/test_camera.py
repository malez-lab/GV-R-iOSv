#!/usr/bin/env python3
"""Self-test for the camera-settings decoder (GoggleViewR/CameraState.swift + DumlProbe.swift).

The decoder is a port of the APK's `a.g` (0.1.13). This file is an independent Python transcription of the same
rules, written from the decompiled smali, plus DUML frame building with the CRCs used by DumlProbe. It checks the exact
strings the APK shows in the "CAMERA SETTINGS" box. Keep the two implementations in step when changing either.
"""
import sys

RES = {4: (1280, 720), 10: (1920, 1080), 45: (2688, 1512), 16: (3840, 2160), 98: (1440, 1080), 95: (2688, 2016), 103: (3840, 2880)}
FPS = {3: 30, 5: 50, 6: 60, 7: 120, 10: 100}
ISO = {1: 25, 2: 50, 3: 100, 4: 200, 5: 400, 6: 800, 7: 1600, 8: 3200, 9: 6400, 10: 12800, 11: 25600}


def crc8(b):
    c = 119
    for x in b:
        c ^= x
        for _ in range(8):
            c = (c >> 1) ^ 140 if c & 1 else c >> 1
    return c & 0xFF


def crc16(b):
    c = 13970
    for x in b:
        c ^= x
        for _ in range(8):
            c = (c >> 1) ^ 33800 if c & 1 else c >> 1
    return c & 0xFFFF


def frame(cmd_set, cmd_id, payload):
    n = 13 + len(payload)
    h = [0x55, n & 0xFF, 4 | (n >> 8)]
    h.append(crc8(h))
    h += [0x2A, 0x28, 0x00, 0x00, 0x40, cmd_set, cmd_id]       # header bytes 4..10 (set at 9, id at 10)
    h += payload
    c = crc16(h)
    return bytes(h + [c & 0xFF, c >> 8])


def u16(p, o):
    return p[o] | (p[o + 1] << 8)


def flagged(v):
    return (v & 0x7FFF) if v & 0x8000 else 0


def pos(v):
    f = flagged(v)
    return f if f > 0 else None


def valid(r, f):
    return r in RES and f in FPS


class Cam:
    def __init__(self):
        self.res = self.fps = self.smode = self.imode = self.iso = self.sden = None

    def feed(self, i, p):
        n = len(p)
        if i == 0x19 and n >= 2:
            pr = None
            if n >= 3 and valid(p[1], p[2]):
                pr = (p[1], p[2])
            if pr is None and valid(p[0], p[1]):
                pr = (p[0], p[1])
            if pr:
                self.res, self.fps = pr
        elif i == 0x1F and n >= 1:
            found = None
            for k in range(n - 1, -1, -1):
                if p[k] == 4:
                    found = 4
                    break
                if p[k] in (0, 1):
                    found = p[k]
            if found is not None:
                self.smode = found
        elif i == 0x29 and n >= 1:
            d = None
            if n >= 5 and p[0] == 0 and p[1] == 1:
                d = pos(u16(p, 2))
            elif n >= 5 and p[0] == 0 and p[3] == 0 and p[4] == 0:
                d = pos(u16(p, 1))
            elif n >= 4 and p[0] == 1:
                d = pos(u16(p, 1))
            elif n >= 2:
                d = pos(u16(p, n - 2))
            if d:
                self.sden = d
        elif i == 0x2B and n >= 1:
            self.imode = p[-1]
            if p[-1] in ISO:
                self.iso = ISO[p[-1]]
        elif i == 0x81 and n >= 0x5B:
            b28, alt = p[0x28], flagged(u16(p, 2))
            if b28 > 0:
                self.sden = b28
            elif alt > 0:
                self.sden = alt
            idx, raw = p[5], u16(p, 0x2B)
            if raw > 0:
                self.iso = raw
            elif idx in ISO:
                self.iso = ISO[idx]
            elif self.iso is None:
                return
            r, f = p[0xD], p[0xE]
            if not valid(r, f):
                r, f = p[0xE], p[0xF]
            if valid(r, f):
                self.res, self.fps = r, f
            if self.smode is None and p[0x14] in (0, 1, 4):
                self.smode = p[0x14]
            self.imode = idx

    def lines(self):
        r = "Resolution: --"
        if self.res in RES:
            r = "Resolution: %dx%d" % RES[self.res] + (" %dfps" % FPS[self.fps] if self.fps in FPS else "")
        v = self.iso or 0
        if self.imode == 0:
            i = "ISO: Auto (%d)" % v if v > 0 else "ISO: Auto"
        else:
            i = "ISO: %d" % v if v > 0 else "ISO: --"
        d = self.sden or 0
        if self.smode in (0, 1):
            s = "Shutter: Auto (1/%d)" % d if d > 0 else "Shutter: Auto"
        else:
            s = "Shutter: 1/%d" % d if d > 0 else "Shutter: --"
        return [r, i, s]


def scan(chunk, cam):
    """Port of DumlProbe.scan (camera part)."""
    b, i = chunk, 0
    while i + 13 <= len(b):
        if b[i] != 0x55:
            i += 1
            continue
        hi = b[i + 2]
        ln = b[i + 1] | ((hi & 3) << 8)
        if (hi & 0xFC) != 4 or ln < 13 or ln > 1023 or i + ln > len(b):
            i += 1
            continue
        if crc8(b[i:i + 3]) != b[i + 3]:
            i += 1
            continue
        if b[i + 9] == 2:
            cam.feed(b[i + 10], list(b[i + 11:i + ln - 2]))
        i += ln


fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    fails += 0 if ok else 1
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else "\n   got  %r\n   want %r" % (got, want)))


# -- individual messages -------------------------------------------------------------------------------------------
c = Cam()
check("empty state", c.lines(), ["Resolution: --", "ISO: --", "Shutter: --"])
scan(frame(2, 0x19, [0, 10, 6]), c)
check("0x19 three bytes -> FHD 60", c.lines()[0], "Resolution: 1920x1080 60fps")
scan(frame(2, 0x19, [16, 5]), c)
check("0x19 two bytes -> 4K 50", c.lines()[0], "Resolution: 3840x2160 50fps")
scan(frame(2, 0x19, [98, 3]), c)
check("0x19 4:3 FHD 30", c.lines()[0], "Resolution: 1440x1080 30fps")
scan(frame(2, 0x19, [1, 2, 3]), c)
check("0x19 invalid keeps old", c.lines()[0], "Resolution: 1440x1080 30fps")

scan(frame(2, 0x2B, [0]), c)
check("0x2b idx 0 -> ISO Auto", c.lines()[1], "ISO: Auto")
scan(frame(2, 0x2B, [5]), c)
check("0x2b idx 5 -> ISO 400 (manual)", c.lines()[1], "ISO: 400")
scan(frame(2, 0x2B, [0]), c)
check("0x2b idx 0 keeps last value -> Auto (400)", c.lines()[1], "ISO: Auto (400)")
scan(frame(2, 0x2B, [11]), c)
check("0x2b idx 11 -> ISO 25600", c.lines()[1], "ISO: 25600")

scan(frame(2, 0x29, [0, 1, 0xF4, 0x81]), c)
check("0x29 layout A -> 1/500", c.lines()[2], "Shutter: 1/500")
scan(frame(2, 0x29, [1, 0xE8, 0x83]), c)
check("0x29 layout C (needs len>=4) falls to tail -> 1/1000", c.lines()[2], "Shutter: 1/1000")
scan(frame(2, 0x29, [1, 0x20, 0x80, 0x00]), c)
check("0x29 layout C -> 1/32", c.lines()[2], "Shutter: 1/32")
scan(frame(2, 0x29, [0x00, 0x00]), c)
check("0x29 no flag bit keeps old", c.lines()[2], "Shutter: 1/32")

scan(frame(2, 0x1F, [1, 0, 4]), c)
check("0x1f a 4 wins -> manual", c.lines()[2], "Shutter: 1/32")
scan(frame(2, 0x1F, [1]), c)
check("0x1f 1 -> auto", c.lines()[2], "Shutter: Auto (1/32)")
scan(frame(2, 0x1F, [7, 7]), c)
check("0x1f no 0/1/4 keeps old", c.lines()[2], "Shutter: Auto (1/32)")

# -- full status block 0x81 ---------------------------------------------------------------------------------------
c = Cam()
p = [0] * 0x5B
p[5] = 6                    # ISO index 6 -> 800
p[0xD], p[0xE] = 45, 7      # 2.7K 120 fps
p[0x14] = 4                 # manual shutter (sticky first value)
p[0x28] = 240               # 1/240
scan(frame(2, 0x81, p), c)
check("0x81 block", c.lines(), ["Resolution: 2688x1512 120fps", "ISO: 800", "Shutter: 1/240"])
p[0x2B], p[0x2C] = 0x40, 0x06   # raw ISO 1600 overrides the table
p[0x14] = 1                     # ignored: shutter mode is sticky once set
scan(frame(2, 0x81, p), c)
check("0x81 raw ISO wins, mode sticky", c.lines(), ["Resolution: 2688x1512 120fps", "ISO: 1600", "Shutter: 1/240"])
p2 = [0] * 0x5B
p2[0xE], p2[0xF] = 95, 3        # shifted resolution position
scan(frame(2, 0x81, p2), c)
check("0x81 shifted res/fps", c.lines()[0], "Resolution: 2688x2016 30fps")
check("0x81 too short ignored", (lambda x: (scan(frame(2, 0x81, [0] * 0x5A), x), x.lines())[1])(Cam()),
      ["Resolution: --", "ISO: --", "Shutter: --"])

# -- framing: chunks with junk, other command sets, bad CRC --------------------------------------------------------
c = Cam()
f1, f2 = frame(2, 0x19, [0, 10, 6]), frame(3, 0x43, [0] * 30)
bad = bytearray(frame(2, 0x2B, [5]))
bad[3] ^= 0xFF
scan(b"\x00\x01junk" + f2 + f1 + bytes(bad), c)
check("junk, other set, bad crc8 skipped", c.lines(), ["Resolution: 1920x1080 60fps", "ISO: --", "Shutter: --"])

print("\n%d failure(s)" % fails)
sys.exit(1 if fails else 0)
