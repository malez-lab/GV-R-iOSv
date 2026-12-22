# APK -> iOS feature port (v0.1.15)

| Feature (APK) | iOS implementation | Status |
|---|---|---|
| USB goggles video | `AccessoryTransport` (all MFi protocols, video-channel detection, retry) + `LiveviewTrigger` (APK `j` thread: wake-up packets) -> `H264Pipeline`. See `docs/USB-link.md` | v0.1.13: link comes up. v0.1.14: `StreamDemux` + access-unit assembly for the garbled/green picture - untested on hardware |
| Camera / GPS text, DUML parse | DumlProbe (unchanged) | worked before |
| **RTMP Scanner switch, rescan, port, locked IP** | `RtmpClient.swift` (subnet scan, RTMP publish to `rtmp://host:port/view`, onGvCam/onGvGps) | new, untested on hardware; v0.1.50: message format checked against Android 0.3.6, see `docs/RTMP-to-Android.md` |
| **Bitrate (kbps) + auto-lower on queue overflow** | `Transcoder.swift` (VideoToolbox decode -> re-encode) | new, untested |
| **Map switch / Open / drone + phone position** | `MapPanel.swift` + `PhoneLocation.swift` (GVMap bridge for gvmap.html). v0.1.15: hidden when the switch is Off, 35 % box on the stage when On, state remembered | new, untested |
| QR popup, Donate (QRIS), Check for updates, Save log | `GoggleViewRApp.swift` | new |
| Permissions | `project.yml` -> Info.plist (location, local network, ATS local; v0.1.15 adds Fly's Bluetooth strings and `audio` / `bluetooth-central` background modes). `KeepAlive.swift` keeps the process alive in the background | done |
| **WebRTC mode** (5-tap switch, address + QR, bitrate) | `WebRtcBroadcaster.swift`: HTTP+WebSocket server on :8080 serving `webrtc-viewer.html`, offer/answer/ice signaling like the APK, video via [stasel/WebRTC](https://github.com/stasel/WebRTC) SPM package | new, untested |
| **Wi-Fi goggles receiver** (Goggles 3, auto-starts when the phone is on the goggles' 192.168.2.x Wi-Fi) | `WifiRx.swift` - port of `WifiRx`: session probe, ACK/NAK bitmap, fragment reassembly, ordered delivery into `H264Pipeline`. Format documented in `docs/GoggleView-WiFi-and-GPS-protocol.md` | new, untested on hardware |
| **Double-tap video -> fullscreen video, back; arrow to restore the head bar** (APK 0.1.13 `GvrDbl`, `GvrArrow`) | `GoggleViewRApp.swift` (`videoFs`, `GvOrientation`) | v0.1.19; arrows re-checked against the APK in v0.1.29 (up arrow was never shown, see CHANGELOG), untested on device |
| **Fullscreen video: landscape only + "4:3 to 16:9" and orientation-lock buttons** (APK `GvrDbl.toggle`, `GvrFsBtn`, `GvrFsIcon`, `a.a`) | `GoggleViewRApp.swift` (`GvOrientation`, `GvAppDelegate`, `FsBar`, `ViewModel.tapCrop/tapLock`) | v0.1.36, untested on device |
| **Portrait map under the video (stacked slot, scrolls with the lower panel)** (APK `GvrStack`, `GvMap.sync`) | `GoggleViewRApp.swift` (`ContentView`, `ViewModel.setMapSlot`), `Panels.swift` | v0.1.35, untested on device |
| **`<` back button in the fullscreen map** (44x44 like the other map buttons, bottom-right in both orientations; SAVE MAP / DISCARD centred beside it in portrait, screen-centred in landscape) | `Web/gvmap.html` (`#bBk`, `#bBar`) + `MapPanel.swift` | v0.1.21, layout checked in headless Chromium, untested on iOS on device |
| **No zoom in menu / About / QR; press highlight on all buttons** (Android WebView tap highlight) | `PressFX.swift`, `Panels.swift`, `Web/*.html` viewport | v0.1.20, untested on device |
| **SAVE MAP replay button + popup, `live()`/`unpin`** (APK `GvMapBridge`, `RepPop` reduced) | `ReplayView.swift` (native floating view, 0.1.44: drag, resize, APK limits), `ClipRecorder` (`hasClip`, `isLive`, `unpin`), `MapPanel` | v0.1.44, untested on device |
| **28 s clip on SAVE MAP** (APK `GvRec.onMap`, `exportLast`) | `ClipRecorder.swift` (ring of the pipeline's CMSampleBuffers, AVAssetWriter passthrough MP4 in Documents), hooks in `H264Pipeline`, `MapPanel` | v0.1.33, untested on device |
| **Goggles flights** (button under Replay -> Flight Data list of the last 3 flight records -> flight map page, pulled files erased on exit) | `GogglesFlights.swift` (DUML export / file service client), `GogglesFlightsView.swift`, `MapPanel` flight mode, `gvmap.html`. See `docs/GOGGLES-FLIGHTS.md` | v0.1.15 (iOS only), untested on device; the flight-record format is still to be decoded, so no track yet |
| Wi-Fi tuning panel (`wifi-panel.html`), clip replay popup / loss detection (Replay Before Loss), rbl download, feature menu, fullscreen 4:3->16:9 button, release notes/about, crash log | not ported - see `docs/APK-GAP-0.1.13.md` | missing |


## Notes
- Wi-Fi mode: join the goggles' Wi-Fi in iOS Settings first (automatic joining needs the Hotspot Configuration entitlement,
  which free sideload certificates do not have). USB wins if both links deliver data.
- Wi-Fi tuning uses the APK defaults (expire 250 ms, ACK every 10 ms, frame wait 60 ms).
- Everything marked "untested" was written without a compiler or the hardware: expect to fix a few build errors on the first
  GitHub Actions run, then verify each switch on the goggles.

