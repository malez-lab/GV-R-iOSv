# GoggleView R APK 0.1.13 vs this iOS port (0.1.19)

Method: decompiled `GoggleViewR_v0_1_13.apk` (package `mod.goggleviewr`, 6 dex files, assets) and compared it with the
0.1.12 APK and with this repo. The web assets (`gvmap.html`, `rtmpc-panel.html`, ...) are byte-identical in both APKs and
in `GoggleViewR/Web`, so every difference is in native Android code.

## What changed from APK 0.1.12 to 0.1.13 (all ported in 0.1.19)
- `GvrDbl.onDoubleTap`: double-tap fullscreen no longer needs a live feed; `GvrDbl.toggle` / `GvMap.doFs0` hide the
  head-bar arrow (`GvrArrow.hideNow`).
- Decoder `m.f`: handling of "decoder discontinuity" reordered (Android MediaCodec only).
- Version strings (0.1.13, build 45). Nothing else.

## Ported (works in this repo, hardware status as noted in PORTING.md)
USB goggles link (MFi, `LiveviewTrigger`, `StreamDemux`), Wi-Fi goggles receiver (`WifiRx`), RTMP scanner/publisher incl.
auto bitrate (`RtmpAuto`), WebRTC mode + signaling server, map overlay (`GvMap`, `PbfFs`, `PhoneLoc`), QR popup, donate,
update check, save log, background keep-alive, double-tap fullscreen video, map back button.

## Missing, but can be ported (ordered by effort)
| APK piece | What it does | iOS effort |
|---|---|---|
| `GvrFsBtn`, `GvrFsIcon` | In fullscreen video a bar (appears on touch, hides after 3 s) with **"4:3 to 16:9"** crop toggle and an orientation-lock icon | small: `videoGravity` fill + a SwiftUI overlay |
| `RelNotes`, `GvrAbout`, `AboutBtn` | Release notes dialog (once per version), About screen | small: sheet with CHANGELOG |
| `GvrCrash` | Uncaught-exception log + main-thread stall watchdog written to the log | small/medium: `NSSetUncaughtExceptionHandler`, signal handler, watchdog timer into `GvLog` |
| `WifiPanel`, `WifiSet`, `WifiTune`, `WifiBoost`, `wifi-panel.html` | Wi-Fi receiver tuning dialog (expire, ACK interval, frame wait, buffer, boost) | small/medium: `WifiRx` already has the parameters, needs the `G.get/set/apply/stat/reset` bridge + sheet |
| `WifiReport` | Text report (device, networks, tuning, statistics) to share | small/medium; list of nearby networks is not available on iOS |
| `RtmpTune` | Advanced socket tuning for the RTMP sender (rcvBuf, window, priority, boost, replace) | medium: iOS uses defaults today |
| `FeatMenu`, `FeatAdp` | Feature menu: choose and reorder the switches (WebRTC, Map Overlay, Replay Before Loss, RTMP Scanner, Wi-Fi Liveview), stored as `feat_order` | medium |
| `GvGogWifi` | Reads the goggles' Wi-Fi name/password from the goggles and shows them | medium: query is a socket protocol (portable); *joining* the Wi-Fi from the app needs the Hotspot Configuration entitlement, which free sideload certificates do not have (join by hand in Settings) |

## Missing and hard
| APK piece | What it does | Why it is hard |
|---|---|---|
| **Replay Before Loss**: `GvRec`, `GvRecExp`, `RepPop`, `RblDl`, `GvScene`, `rbl_ref.bin` | Records a rolling H.264 clip, detects the goggles' "no signal" banner / standby picture by correlating sampled pixels with `rbl_ref.bin`, then lets you replay the seconds before the loss (map button `bRep`) and export an MP4 | Needs a ring buffer of encoded frames, an `AVAssetWriter` muxer, an `AVPlayer` popup with seek/export, and a pixel sampler on `CVPixelBuffer` replacing Android `PixelCopy`. The detection reference format is undocumented. About a week of work, and it must be tuned on real goggles. |
| `m` (video decoder, 60 methods), `VideoDecoder` | MediaCodec decoder with IDR replay, diagnostics, wifi force | Already replaced by VideoToolbox (`H264Pipeline`); behaviour differs, not a 1:1 port |

## Not possible or not meaningful on iOS
- `RamClean` (KILL_BACKGROUND_PROCESSES), `GvrBat` (battery-optimisation exemption), `GvrWvGate` (Android System WebView update check),
  `UpdChk` self-install of an APK (REQUEST_INSTALL_PACKAGES, `UpdRx`), `WebRtcHotspotBtn` (toggling the phone hotspot): iOS has no equivalent
  (the repo opens the release page / uses `KeepAlive` instead).
- Android USB accessory (AOA): replaced by the MFi accessory session, which works.
- Joining the goggles' Wi-Fi automatically (see `GvGogWifi`), forcing background network access, immersive-sticky system UI:
  limited by iOS; fullscreen uses the hidden status bar and (iOS 16+) a landscape request.
