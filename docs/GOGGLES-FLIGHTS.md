# Goggles flights (v0.1.15)

The button under Replay in the fullscreen map opens **Flight Data**: the last 3 flights stored on the goggles, pulled over the
same accessory link that carries the video. Tapping one opens the fullscreen map in *flight mode*. All pulled data is erased when
the app is closed.

## Wire protocol (decoded from a USB capture of DJI Fly exporting the goggles' logs)

Frames are normal DUML (`55 len ver crc8 src dst seq(LE) type set id payload crc16`), phone `0x0A` -> goggles `0x5D`,
command set `0x00`. On the MFi `logiclink` pipe they are wrapped like every other packet (`55 CC 49 57 len16 00 00`).

| Direction | type | id | payload | meaning |
|---|---|---|---|---|
| phone -> goggles | `40` | `EA` | `0A 01 01` | enter export mode; the answer (`C0`) is `00 0A 01 01 00 <path>` - the path of `export_list.json` |
| phone -> goggles | `00` | `EA` | `0A 01 05` | keep-alive, once a second while files are read |
| phone -> goggles | `40` | `2A` | `08 <n> <path> 09 01 <flag>` | read a file. `flag 00` = plain (the info JSON, path padded to 128 B), `flag 04` = DJI's encrypted export |
| goggles -> phone | `C0` | `2A` | `00` | request accepted |
| goggles -> phone | `40` | `2A` | `01 <size u32> <n> <name> 00 01 <01/05>` | file info (`05` = encrypted, name ends in `.enc`) |
| phone -> goggles | `80` | `2A` | `00 D0 03 A0 0F 01 01` | ack of the file info (chunk size 976, window 4000), same seq as the info frame |
| goggles -> phone | `00` | `2A` | `04 <idx u32> <976 B>` | data chunk |
| phone -> goggles | `80` | `2A` | `00 <idx u32>` (seq 0) | progress ack: last chunk received in order |
| goggles -> phone | `40` | `2A` | `03 <md5 16 B>` | end of file; MD5 of all data bytes (checked: 46 of 46 files in the capture) |
| phone -> goggles | `80` | `2A` | `00` | ack of the digest, same seq |

`export_list.json` (`log_list`, `boot_list`) lists every log with `path`, `module`, `size`, `mtime` (epoch), `boot_index`.
`FLY-<flight>-<n>.DAT` (module `flyctrl`) are the per-flight logs; `GFLY-*.DAT` (module `gls_flyctrl`) are per-session logs of
the goggles. A flight's end time is the log's `mtime`; its start is estimated from the previous log of the same power-on
(`boot_index`) or, for the first one, from the power-on time (`boot_list[].ctime`) - the "about m:ss" shown in the list.

## Why the flight map has no track yet

Everything the goggles export from `/blackbox/flight*` is a `LOGH` container with an encrypted payload (entropy 8.0 over the
whole file; the header only holds the product name and serial). DJI Fly asks for it with request flag `04`; the goggles never
give out a plain copy of these logs. GoggleViewR therefore pulls and verifies them but cannot read coordinates from them, and
the flight page shows a note. `GogglesFlightTrackDecoder.decode` is the one place a decoder for a readable format would go;
it must return `[lat, lon]` pairs, the page does the rest (green start dot, orange track, aircraft arrow at the last point).

## Erase on exit

Files are written to `tmp/GogglesFlights/` and removed by: the Exit button (`ViewModel.exitApp`), `applicationWillTerminate`,
and `ViewModel.start()` (leftovers of a run that was killed). The live map, the saved map and the 28 s clip are never touched by
the flight page (`MapHandler.flightMode` ignores `saveMap`, `unsave`, `unpin`, `replay`, `boxRect`, `fs`).
