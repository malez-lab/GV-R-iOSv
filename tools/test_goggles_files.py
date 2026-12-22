#!/usr/bin/env python3
"""v0.1.15 self-test: goggles file service framing (GogglesFlights.swift) and the flight-list rules.

Golden frames are the bytes DJI Fly sent to the goggles in a USB capture of an export; the Swift DumlBuilder must
produce exactly the same bytes. The rest is a reference model of the client / parser rules (same numbers as the Swift).
"""
import hashlib, json, struct, sys

def crc8(d, init=0x77):
    c = init
    for b in d:
        c ^= b
        for _ in range(8): c = (c >> 1) ^ 0x8C if c & 1 else c >> 1
    return c

def crc16(d, init=0x3692):
    c = init
    for b in d:
        c ^= b
        for _ in range(8): c = (c >> 1) ^ 0x8408 if c & 1 else c >> 1
    return c

def frame(src, dst, seq, ftype, cset, cid, payload):
    n = 13 + len(payload)
    d = bytearray(n)
    d[0] = 0x55; d[1] = n & 0xFF; d[2] = ((n >> 8) & 3) | 4
    d[3] = crc8(d[:3])
    d[4] = src; d[5] = dst; d[6] = seq & 0xFF; d[7] = seq >> 8
    d[8] = ftype; d[9] = cset; d[10] = cid
    d[11:11 + len(payload)] = payload
    c = crc16(d[:n - 2])
    d[n - 2] = c & 0xFF; d[n - 1] = c >> 8
    return bytes(d)

PH, GO = 0x0A, 0x5D
fails = 0
def check(name, ok):
    global fails
    print(("ok   " if ok else "FAIL ") + name)
    if not ok: fails += 1

# --- golden frames (phone -> goggles) ---
check("export enter  0A 01 01", frame(PH, GO, 0x276c, 0x40, 0, 0xEA, bytes([0x0A, 1, 1])).hex() == "551004560a5d6c274000ea0a01015d29")
check("export keepalive 0A 01 05", frame(PH, GO, 0x2782, 0x00, 0, 0xEA, bytes([0x0A, 1, 5])).hex() == "551004560a5d82270000ea0a01054645")
p = b"/blackbox/flight0642/dji_dsp/dsp-0642-01.log"
check("read request (log, flag 04)", frame(PH, GO, 0x2783, 0x40, 0, 0x2A, bytes([8, len(p)]) + p + bytes([9, 1, 4])).hex() ==
      "553e044b0a5d832740002a082c2f626c61636b626f782f666c69676874303634322f646a695f6473702f6473702d303634322d30312e6c6f67090104d495")
p = b"/blackbox/info/export_list.json".ljust(128, b"\0")
check("read request (export_list, padded to 128, flag 00)", frame(PH, GO, 0x276d, 0x40, 0, 0x2A, bytes([8, 128]) + p + bytes([9, 1, 0])).hex() ==
      "559204e80a5d6d2740002a08802f626c61636b626f782f696e666f2f6578706f72745f6c6973742e6a736f6e" + "00" * 97 + "0901006953")
check("file-info ack", frame(PH, GO, 0x0075, 0x80, 0, 0x2A, bytes([0, 0xD0, 3, 0xA0, 0x0F, 1, 1])).hex() == "5514046d0a5d750080002a00d003a00f0101be3c")
check("progress ack (chunk 0x72)", frame(PH, GO, 0, 0x80, 0, 0x2A, bytes([0]) + struct.pack("<I", 0x72)).hex() == "551204c70a5d000080002a0072000000fb2c")
check("digest ack", frame(PH, GO, 0x00e9, 0x80, 0, 0x2A, bytes([0])).hex() == "550e04660a5de90080002a009a7f")

# --- file transfer model: 976-byte chunks, md5 of everything ---
data = bytes((i * 7 + 3) & 0xFF for i in range(5000))
chunks = [data[i:i + 976] for i in range(0, len(data), 976)]
check("chunk count = ceil(size/976)", len(chunks) == (len(data) + 975) // 976 == 6)
md5 = hashlib.md5()
for c in chunks: md5.update(c)
check("md5 over the chunks = md5 of the file", md5.digest() == hashlib.md5(data).digest())
ack_idx = len(chunks) - 1
check("final ack index is the last chunk", struct.pack("<I", ack_idx) == bytes([5, 0, 0, 0]))

# --- flight list rules (GogglesFlightList.parse) ---
def parse(j, count=3):
    logs = j["log_list"]
    boots = {b["boot_index"]: b["ctime"] for b in j.get("boot_list", [])}
    def collect(m):
        return sorted([e for e in logs if e["module"] == m and e["mtime"] > 86400 * 366], key=lambda e: e["mtime"])
    raws, session = collect("flyctrl"), False
    if not raws: raws, session = collect("gls_flyctrl"), True
    out = []
    for i, r in enumerate(raws):
        start = raws[i - 1]["mtime"] if i > 0 and raws[i - 1]["boot_index"] == r["boot_index"] else boots.get(r["boot_index"])
        name = r["path"].rsplit("/", 1)[1].rsplit(".", 1)[0]
        out.append(("-".join(name.split("-")[1:]), r["mtime"], start, session))
    return list(reversed(out[-count:]))

T = 1_797_800_000
def e(mod, path, boot, mt): return {"module": mod, "path": path, "boot_index": boot, "mtime": mt, "size": 1000}
j = {"log_list": [
        e("flyctrl", "/blackbox/flight0639/flyctrl/FLY-0639-01.DAT", 10, T + 100),
        e("flyctrl", "/blackbox/flight0639/flyctrl/FLY-0639-02.DAT", 10, T + 200),
        e("flyctrl", "/blackbox/flight0640/flyctrl/FLY-0640-01.DAT", 11, T + 5000),
        e("flyctrl", "/blackbox/flight0641/flyctrl/FLY-0641-01.DAT", 12, T + 9000),
        e("flyctrl", "/blackbox/flight0600/flyctrl/FLY-0600-01.DAT", 5, 0),           # clock not set -> ignored
        e("gls_flyctrl", "/blackbox/flight0641/gls_flyctrl/GFLY-0641-01.DAT", 12, T + 9001)],
     "boot_list": [{"boot_index": 10, "ctime": T - 50}, {"boot_index": 11, "ctime": T + 4000}, {"boot_index": 12, "ctime": T + 8500}]}
r = parse(j)
check("last 3 flights, newest first", [x[0] for x in r] == ["0641-01", "0640-01", "0639-02"])
check("start = previous log of the same power-on", r[2][2] == T + 100)
check("start = power-on time for the first log of a boot", r[0][2] == T + 8500 and r[1][2] == T + 4000)
j2 = {"log_list": [e("gls_flyctrl", "/blackbox/flight0641/gls_flyctrl/GFLY-0641-01.DAT", 12, T + 9001)], "boot_list": []}
r2 = parse(j2)
check("falls back to session logs when no per-flight log exists", r2 == [("0641-01", T + 9001, None, True)])

print("\nall passed" if fails == 0 else "\n%d FAILED" % fails)
sys.exit(1 if fails else 0)
