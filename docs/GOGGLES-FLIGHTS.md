# Goggles flights (v0.1.15)

The button under Replay in the fullscreen map opens **Flight Data**: the last 3 flight records (`/blackbox/flight_record/DJIFlightRecord_*.txt`)
stored on the goggles, pulled over the same accessory link that carries the video. Tapping one opens the fullscreen map in *flight mode*. All pulled data is erased when
the app is closed.

## Wire protocol (decoded from a USB capture of DJI Fly exporting the goggles' logs)

Frames are normal DUML (`55 len ver crc8 src dst seq(LE) type set id payload crc16`), goggles service `0x5D`, command set `0x00`.
Sender: `0x0A` (PC) on the raw USB bulk interface (Mac capture, Android probe); on the iPhone's MFi link the app is `0x02`
(mobile app) like all its other packets, so the client tries `0x02`, then `0x0A`. On the MFi `logiclink` pipe they are wrapped like every other packet (`55 CC 49 57 len16 00 00`).

| Direction | type | id | payload | meaning |
|---|---|---|---|---|
| phone -> goggles | `40` | `EA` | `0A 01 01` | enter export mode; the answer (`C0`) is `00 0A 01 01 00 <path>` - the path of `export_list.json` |
| phone -> goggles | `00` | `EA` | `0A 01 05` | keep-alive, once a second while files are read |
| phone -> goggles | `40` | `2A` | `06 <n> <dir>` | scan a directory; the answer (`C0`) is `00 <n> <path>` - a JSON listing (`target_path_list`: `path`, `name`, `type`, `time` UTC, `size` as text) written by the goggles, read afterwards with flag `00` |
| phone -> goggles | `40` | `2A` | `08 <n> <path> 09 01 <flag>` | read a file. `flag 00` = plain (the info JSON, path padded to 128 B), `flag 04` = DJI's encrypted export |
| goggles -> phone | `C0` | `2A` | `00` | request accepted |
| goggles -> phone | `40` | `2A` | `01 <size u32> <n> <name> 00 01 <01/05>` | file info (`05` = encrypted, name ends in `.enc`) |
| phone -> goggles | `80` | `2A` | `00 D0 03 A0 0F 01 01` | ack of the file info (chunk size 976, window 4000), same seq as the info frame |
| goggles -> phone | `00` | `2A` | `04 <idx u32> <976 B>` | data chunk |
| phone -> goggles | `80` | `2A` | `00 <idx u32>` (seq 0) | progress ack: last chunk received in order |
| goggles -> phone | `40` | `2A` | `03 <md5 16 B>` | end of file; MD5 of all data bytes (checked: 46 of 46 files in the capture) |
| phone -> goggles | `80` | `2A` | `00` | ack of the digest, same seq |

## Second message layout (iPhone link)

Over the MFi `logiclink` pipe the goggles answer some requests (the `0x2A` file service) inside a 24-byte container that is the wrapper
payload (it starts with `21 12 AD DE`) around a **complete DUML frame**:

```
21 12 AD DE | 00 00 <dst idx> <dst type> | <src idx> <src type> 00 00 | seq lo hi | type | set | id (u32 LE) | len (u32 LE) | DUML frame (len bytes)
```

The header repeats the addresses (`type | index << 5`: `02 1D` = `0x5D`, `00 02` = `0x02`), seq, type, set and id of the frame inside.
Real sample (scan answer): container `2112adde 00000002 021d0000 0227c000 2a000000 27000000` + frame
`55 27 04 15 5d 02 0227 c0 00 2a 00 18 "/blackbox/info/list.json" 4673` = from `0x5D` to `0x02`, seq `0x2702`, type `C0`, payload `00 18 <path>`.
`StreamDemux.onDuss` hands the container to `GogglesFileClient`, which unwraps it (`DumlMsg(alt:)`) and runs the frame through the
same state machine as any DUML frame. (The first version read the frame's first byte `0x55` as a payload status byte: "refused, code 85".)
The first 12 containers are written to the log in full (`flights: rx alt layout ...`).

**Containers longer than one wrapper frame.** The goggles cut wrapper frames at 4096 bytes. A file is sent as one container holding all its
chunk frames end to end (`len` = their total, e.g. 6553 B for the 7 chunks of a 6427 B file); the first wrapper frame carries the 24-byte
header and the first 4072 bytes, the next wrapper frame carries the remaining bytes **with no header at all** (log: `non-DUML payload
(2481 B): 745265636f72645f...` = `tRecord_2026-12-17_...`). `StreamDemux` keeps the first part and appends the following non-DUML,
non-video wrapper payloads until `24 + len` bytes are there, then delivers the container; `DumlMsg.altFrames` unpacks the frames.

## Which files

A probe log of the goggles (all of `/blackbox/`, 1962 entries) shows two kinds of flight data:

* `/blackbox/flight<N>/...` - the goggles' own logs (`FLY-*.DAT`, `GFLY-*.DAT`, ...). Exported with flag `04` they come as an encrypted
  `LOGH` container (entropy 8.0, the header only holds product name and serial); nothing readable inside.
* `/blackbox/flight_record/DJIFlightRecord_<date>_[<hh-mm-ss>].txt` - DJI-Fly-style flight records (20 KB - 4 MB), listed as plain files.
  **These are what the Flight Data list uses.** A record's end time is the file's modification time (UTC in the listing), its start
  time is in the name (goggles clock, read in the phone's time zone).

## Opening a record (track on the map)

Format and method come from the Android build (`mod.gvflights`, decompiled with apktool / jadx); `FlightLog.swift` is a port of its reader.

1. Tap a flight in the list. The pulled `DJIFlightRecord_*.txt` is parsed (`FlightLog.parse`): format version 13 or 14 is needed
   (older ones are plain and not supported here), header at byte 100, aux block with the key-set version and department.
2. The records (`type | len16 | data | 0xFF`) are scrambled with an XOR keystream (CRC-64 of a seed byte) and the ones holding the GPS
   track are AES-256-CBC encrypted. The key blobs (record type 56, groups separated by type 50) are sent to DJI:
   `POST https://dev.dji.com/openapi/v1/flight-records/keychains`, header `Api-Key`, body
   `{"version":<aux>,"department":<n>,"keychainsArray":[[{"featurePoint":"FR_Standardization_Feature_Base_1","aesCiphertext":"<b64>"},...],...]}`.
   The answer gives an IV (16 B) and a key (32 B) per feature point and group. **This needs internet** (the phone, not the goggles).
3. The OSD records (type 1) are decrypted - the CBC chain continues from the last ciphertext block of the previous record of the same
   feature point - and give lon / lat (radians, f64 at 0 / 8), altitude (i16 / 10 at 16), speed (u16 / 10 at 42); positions with a
   GPS fix (flags at 33 / 34) are kept when there are at least two.
4. The track `{"p":[[lat,lon],...],"h":<heading>,"z":17}` is handed to the log map page `gvflight.html` through `GVMap.loadMap()`.

`gvflight.html` is the page of the Android app (the live map page without the SAVE MAP / DISCARD / Replay bar, with the banner
`THIS FLIGHT IS FROM THE GOGGLES LOGS`) plus the `<` back button (bottom-right, the same 44x44 box as the live map's `<`; the banner stops
left of it). `<` calls `GVMap.flightBack()` and returns to the list.

The API key is `DjiApiKey.builtin` in `FlightLog.swift` (the SDK key of the DJI Open API app, the same one as `BUILTIN_KEY` in the Android
app). It is only sent to `dev.dji.com`. Anyone who can read the repository or the IPA can read it.

## Incomplete syncs (v0.1.16)

A pass that leaves a record missing is followed by a new export session that pulls only the missing ones (5 passes in all).
If records are still missing, the next SYNC keeps the pulled ones and fetches the rest; everything is re-read only after a
complete sync. A transfer that is quiet for 1 s gets the last progress ack again; it fails after 10 s.

## Erase on exit

Files are written to `tmp/GogglesFlights/` and removed by: the Exit button (`ViewModel.exitApp`), `applicationWillTerminate`,
and `ViewModel.start()` (leftovers of a run that was killed). The live map, the saved map and the 28 s clip are never touched by
the flight page (`MapHandler.flightMode` ignores `saveMap`, `unsave`, `unpin`, `replay`, `boxRect`, `fs`).
