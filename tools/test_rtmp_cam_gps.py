#!/usr/bin/env python3
"""Checks the onGvCam / onGvGps data messages the iOS RTMP Scanner sends against a
port of the receiving side in GoggleView Android 0.3.6 (mod.goggleview.RtmpIn).

 iOS side : RtmpClient.swift  RtmpSession.sendMsg / sendCam / sendGps, Amf.str
 Android  : RtmpIn.Conn.readLoop -> dispatch(18) -> cam() -> Lens.camText / DumlProbe.remote
            MainActivity.camApply: line 0 = resolution, line 1 = ISO, line 2 = shutter

Run:  python3 tools/test_rtmp_cam_gps.py
"""
import re, struct, sys

# ---- iOS sender (same bytes as RtmpSession.sendMsg, Amf.str) ----------------------------
def amf_str(s):
    u = s.encode(); return bytes([2]) + struct.pack(">H", len(u)) + u

def send_msg(csid, mtype, sid, ts, data, out_chunk):
    ext = ts >= 0xFFFFFF
    t = 0xFFFFFF if ext else ts
    o = bytearray([csid]) + t.to_bytes(3, "big") + len(data).to_bytes(3, "big") + bytes([mtype]) + sid.to_bytes(4, "little")
    eb = struct.pack(">I", ts) if ext else b""
    o += eb
    off = 0
    while off < len(data):
        n = min(out_chunk, len(data) - off)
        o += data[off:off + n]; off += n
        if off < len(data): o += bytes([csid | 0xC0]) + eb
    return bytes(o)

# ---- Android receiver (port of RtmpIn.Conn.readLoop / dispatch / cam) --------------------
class Rd:
    def __init__(s, b): s.b = b; s.p = 0
    def u8(s): v = s.b[s.p]; s.p += 1; return v
    def u16(s): v = (s.b[s.p] << 8) | s.b[s.p + 1]; s.p += 2; return v
    def u32(s): v = struct.unpack(">I", s.b[s.p:s.p + 4])[0]; s.p += 4; return v
    def str(s, n): v = s.b[s.p:s.p + n].decode(); s.p += n; return v

def amf_read(r):
    t = r.u8()
    if t == 0: v = struct.unpack(">d", r.b[r.p:r.p + 8])[0]; r.p += 8; return v
    if t == 1: return r.u8() != 0
    if t == 2: return r.str(r.u16())
    if t in (3, 8):
        if t == 8: r.u32()
        d = {}
        while True:
            n = r.u16()
            if n == 0: break
            k = r.str(n); d[k] = amf_read(r)
        assert r.u8() == 9; return d
    if t in (5, 6, 13): return None
    raise ValueError("amf type %d" % t)

class Android:
    def __init__(s): s.in_chunk = 128; s.chunks = {}; s.cam_txt = None; s.lat = s.lon = None; s.pos = 0
    def feed(s, data):
        r = Rd(data)
        while r.p < len(data):
            b = r.u8(); fmt = b >> 6; csid = b & 63
            if csid == 0: csid = r.u8() + 64
            c = s.chunks.setdefault(csid, dict(len=0, type=0, sid=0, ext=False, buf=None, got=0))
            if fmt == 0:
                ts = int.from_bytes(r.b[r.p:r.p + 3], "big"); r.p += 3
                c["len"] = int.from_bytes(r.b[r.p:r.p + 3], "big"); r.p += 3
                c["type"] = r.u8(); r.p += 4; c["ext"] = ts == 0xFFFFFF
                if c["ext"]: r.p += 4
                c["got"] = 0; c["buf"] = None
            elif fmt == 3 and c["ext"]: r.p += 4
            if c["buf"] is None: c["buf"] = bytearray(c["len"]); c["got"] = 0
            n = min(s.in_chunk, c["len"] - c["got"])
            c["buf"][c["got"]:c["got"] + n] = r.b[r.p:r.p + n]; r.p += n; c["got"] += n
            if c["got"] >= c["len"]:
                m = bytes(c["buf"]); c["buf"] = None; s.dispatch(c["type"], m)
    def dispatch(s, t, m):
        if t == 1: s.in_chunk = struct.unpack(">I", m[:4])[0] & 0x7FFFFFFF
        elif t == 18: s.cam(m)
    def cam(s, m):                                   # RtmpIn.Conn.cam
        r = Rd(m); name = amf_read(r); val = amf_read(r)
        if isinstance(val, str):
            if name == "onGvCam": s.cam_txt = val
            elif name == "onGvGps":                  # DumlProbe.remote
                p = val.split(","); s.lat = float(p[0]); s.lon = float(p[1]); s.pos += 1

def ratio_code(line0):                                # Lens.camText
    if "16:9" in line0: return 2
    if "4:3" in line0: return 1
    m = re.search(r"(\d{3,5})\s*[xX]\s*(\d{3,5})", line0)
    if m: return 2 if int(m.group(1)) * 9 > int(m.group(2)) * 14 else 1
    return 0

def main():
    ok = True
    def check(name, cond):
        nonlocal ok; print(("PASS " if cond else "FAIL ") + name); ok &= bool(cond)
    a = Android()
    a.feed(send_msg(2, 1, 0, 0, struct.pack(">I", 4096), 128))        # set chunk size 4096
    cam = "Resolution: 3840x2160 30fps\nISO: Auto (400)\nShutter: Auto (1/500)"
    a.feed(send_msg(5, 18, 1, 0, amf_str("onGvCam") + amf_str(cam), 4096))
    l = a.cam_txt.split("\n")
    check("onGvCam arrives intact (3 lines)", a.cam_txt == cam and len(l) == 3)
    check("line 0 = Resolution (Android camApply F)", l[0].startswith("Resolution: "))
    check("line 1 = ISO (Android G)", l[1].startswith("ISO: "))
    check("line 2 = Shutter (Android H)", l[2].startswith("Shutter: "))
    check("Lens.camText reads 16:9 from 3840x2160", ratio_code(l[0]) == 2)
    check("Lens.camText reads 4:3 from 2688x2016", ratio_code("Resolution: 2688x2016 30fps") == 1)
    a.feed(send_msg(5, 18, 1, 0, amf_str("onGvGps") + amf_str("-7.5517300,112.0140100,42"), 4096))
    check("onGvGps -> DumlProbe.remote lat/lon", (a.lat, a.lon, a.pos) == (-7.55173, 112.01401, 1))
    a.feed(send_msg(5, 18, 1, 0, amf_str("onGvCam") + amf_str("x" * 5000), 4096))  # > 1 chunk: fmt-3 continuation path
    check("long message split in chunks reassembles", a.cam_txt == "x" * 5000)
    sys.exit(0 if ok else 1)

main()
