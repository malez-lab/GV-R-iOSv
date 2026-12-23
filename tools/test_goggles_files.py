#!/usr/bin/env python3
"""v0.1.15 self-test: goggles file service framing (GogglesFlights.swift) and the flight-record list rules.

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
check("directory scan request (06)", frame(PH, GO, 0x2792, 0x40, 0, 0x2A, bytes([6, 17]) + b"/blackbox/system/").hex() == "5520047b0a5d922740002a06112f626c61636b626f782f73797374656d2f1fab")
check("digest ack", frame(PH, GO, 0x00e9, 0x80, 0, 0x2A, bytes([0])).hex() == "550e04660a5de90080002a009a7f")

# --- the same frames sent as the mobile app (0x02), as on the iPhone link ---
f2 = frame(0x02, GO, 0x2800, 0x40, 0, 0xEA, bytes([0x0A, 1, 1]))
check("export enter as 0x02 is a valid DUML frame", f2[4] == 0x02 and crc8(f2[:3]) == f2[3] and crc16(f2[:-2]) == f2[-2] | f2[-1] << 8)

# --- the goggles' second message layout (iPhone link): 24-byte container + a complete DUML frame, from a real app log ---
def parse_alt(b):
    assert b[:4] == bytes([0x21, 0x12, 0xAD, 0xDE])
    n = struct.unpack("<I", b[20:24])[0]
    f = b[24:24 + n]
    assert len(f) == n and f[0] == 0x55 and crc8(f[:3]) == f[3] and crc16(f[:-2]) == f[-2] | f[-1] << 8
    return dict(src=f[4], dst=f[5], seq=f[6] | f[7] << 8, type=f[8], set=f[9], id=f[10], payload=f[11:-2], n=n)
alt = bytes.fromhex("2112adde00000002021d00000227c0002a00000027000000"
                    "552704155d020227c0002a00182f626c61636b626f782f696e666f2f6c6973742e6a736f6e4673")
m = parse_alt(alt)
check("alt layout: container is 24 bytes + a 39-byte DUML frame (63 B in the log)", len(alt) == 63 and m["n"] == 39)
check("alt layout: embedded frame has valid CRCs, from 0x5D to 0x02, seq 0x2702, type C0, id 2A",
      (m["src"], m["dst"], m["seq"], m["type"], m["set"], m["id"]) == (0x5D, 0x02, 0x2702, 0xC0, 0, 0x2A))
check("scan answer: 00 <n> <path> = /blackbox/info/list.json (the old parser read 0x55 as error code 85)",
      m["payload"][0] == 0 and m["payload"][2:2 + m["payload"][1]] == b"/blackbox/info/list.json")

# --- a file (list.json, 6427 B) sent as ONE container of 7 chunk frames, cut into wrapper frames of 4096 bytes (real log numbers) ---
def altframes(c):
    assert c[:4] == bytes([0x21, 0x12, 0xAD, 0xDE])
    end = min(len(c), 24 + struct.unpack("<I", c[20:24])[0]); i = 24; out = []
    while i + 13 <= end and c[i] == 0x55:
        L = c[i + 1] | (c[i + 2] & 3) << 8
        if L < 13 or i + L > end: break
        f = c[i:i + L]; assert crc8(f[:3]) == f[3] and crc16(f[:-2]) == f[-2] | f[-1] << 8
        out.append(dict(type=f[8], id=f[10], payload=f[11:-2])); i += L
    return out

class Reasm:                       # model of StreamDemux: first wrapper frame has the header, the next ones carry the rest
    def __init__(self): self.buf = b""; self.need = 0; self.out = []
    def feed(self, p):
        magic = p[:4] == bytes([0x21, 0x12, 0xAD, 0xDE])
        if self.need and not magic and p[:1] != b"\x55":
            self.buf += p
            if len(self.buf) >= self.need:
                self.out.append(self.buf[:self.need]); rest = self.buf[self.need:]; self.buf = b""; self.need = 0
                if rest: self.feed(rest)
            return
        if magic:
            total = 24 + struct.unpack("<I", p[20:24])[0]
            if total > len(p): self.buf, self.need = p, total
            else:
                self.out.append(p[:total])
                if len(p) > total: self.feed(p[total:])

filedata = bytes((i * 13 + 7) & 0xFF for i in range(6427))
frames = [frame(GO, 0x02, i + 1, 0x00, 0, 0x2A, bytes([4]) + struct.pack("<I", i) + filedata[i * 976:(i + 1) * 976]) for i in range((len(filedata) + 975) // 976)]
body = b"".join(frames)
check("7 chunk frames = 6553 bytes (6 x 994 + 589), as in the log", len(frames) == 7 and len(body) == 6553)
cont = bytes.fromhex("2112adde00000002021d000001000000" + "2a000000") + struct.pack("<I", len(body)) + body
check("container = 24 + 6553 = 6577 B, cut as 4096 + 2481", len(cont) == 6577 and len(cont[4096:]) == 2481)
r = Reasm(); r.feed(cont[:4096])
check("first wrapper frame alone is not delivered", r.out == [] and r.need == 6577)
r.feed(cont[4096:])
check("reassembled container is delivered whole", r.out == [cont])
fr = altframes(r.out[0])
check("all 7 chunk frames unpacked with valid CRCs, indices 0..6", [struct.unpack("<I", f["payload"][1:5])[0] for f in fr] == list(range(7)))
check("chunk data re-joins to the original file (md5)", hashlib.md5(b"".join(f["payload"][5:] for f in fr)).digest() == hashlib.md5(filedata).digest())
check("a DUML frame between the two halves is not mistaken for the continuation", (lambda x: (x.feed(cont[:4096]), x.feed(frame(GO, 2, 9, 0x40, 0, 0x2A, b"\x09\x02\0\0\0")), x.feed(cont[4096:]), x.out == [cont])[-1])(Reasm()))

# --- file transfer model: 976-byte chunks, md5 of everything ---
data = bytes((i * 7 + 3) & 0xFF for i in range(5000))
chunks = [data[i:i + 976] for i in range(0, len(data), 976)]
check("chunk count = ceil(size/976)", len(chunks) == (len(data) + 975) // 976 == 6)
md5 = hashlib.md5()
for c in chunks: md5.update(c)
check("md5 over the chunks = md5 of the file", md5.digest() == hashlib.md5(data).digest())
ack_idx = len(chunks) - 1
check("final ack index is the last chunk", struct.pack("<I", ack_idx) == bytes([5, 0, 0, 0]))

# --- flight record list rules (GogglesFlightList.parse) ---
import datetime, re

def parse(listing, tz_hours, count=3):
    """listing = parsed list.json; times in the listing are UTC, the file name carries the goggles' local start time."""
    out = []
    for e in listing["target_path_list"]:
        name = e.get("name") or e["path"].rsplit("/", 1)[-1]
        if not (name.startswith("DJIFlightRecord_") and name.endswith(".txt")): continue
        end = datetime.datetime.strptime(e["time"], "%Y-%m-%d %H:%M:%S").replace(tzinfo=datetime.timezone.utc)
        stem = name[len("DJIFlightRecord_"):-4].replace("[", "").replace("]", "")
        start = datetime.datetime.strptime(stem, "%Y-%m-%d_%H-%M-%S").replace(tzinfo=datetime.timezone(datetime.timedelta(hours=tz_hours)))
        dur = (end - start).total_seconds()
        out.append((stem.replace("_", " "), end, start, dur if 0 < dur < 12 * 3600 else None, int(e["size"])))
    out.sort(key=lambda x: x[0], reverse=True)       # by file name (= start time), like the Android app
    return out[:count]

def ent(name, t, size="1000"):
    return {"path": "/blackbox//flight_record/" + name, "name": name, "type": 1, "time": t, "size": size}
listing = {"target_path": "/blackbox/flight_record/", "target_path_list": [
    ent("DJIFlightRecord_2026-12-19_[06-25-15].txt", "2026-12-18 23:34:50", "3991583"),
    ent("DJIFlightRecord_2026-12-19_[06-25-05].txt", "2026-12-18 23:25:08", "20285"),
    ent("DJIFlightRecord_2026-12-19_[06-16-31].txt", "2026-12-18 23:22:17", "1971771"),
    ent("DJIFlightRecord_2026-12-17_[10-11-16].txt", "2026-12-17 03:14:22", "1012925"),
    {"path": "/blackbox//flight_record/readme.txt", "name": "readme.txt", "type": 1, "time": "2026-12-19 00:00:00", "size": "3"},
    {"path": "/blackbox//tags/tag_hist.json", "name": "tag_hist.json", "type": 1, "time": "1970-01-01 00:00:04", "size": "162"}]}
r = parse(listing, 7)
check("only DJIFlightRecord_*.txt, newest first, 3 of them", [x[0] for x in r] == ["2026-12-19 06-25-15", "2026-12-19 06-25-05", "2026-12-19 06-16-31"])
check("start from the file name (UTC+7), end from the listing (UTC)", r[0][2].utcoffset() == datetime.timedelta(hours=7) and r[0][1].hour == 23)
check("duration = end - start (9 min 35 s for the first record)", round(r[0][3]) == 575)
check("size comes from the listing (string)", r[0][4] == 3991583)
check("a start after the end gives no duration", parse(listing, -12)[0][3] is None)
print("\nall passed" if fails == 0 else "\n%d FAILED" % fails)
sys.exit(1 if fails else 0)
