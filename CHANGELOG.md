# Changelog

## 0.1.23
- WebRTC "Waiting for Video Feed..." now matches the APK (decompiled with apktool): native text, orange 0xFFFFA400, bold 28, centered, max 2 lines, 16 padding, black background and shadow; the three dots blink without shifting the text.

## 0.1.22
- Fullscreen live video (double-tap, landscape): the map box is hidden instead of being stretched to the full height.
- Fullscreen map, landscape: SAVE MAP / DISCARD are back at the exact centre of the screen; the `<` button stays in the
  bottom-right corner. Portrait is unchanged (buttons centred left of the `<`).
- WebRTC waiting text is orange (the radar's rgb(255,164,0)) instead of white.

## 0.1.21
- Fullscreen map: the `<` button is at the bottom-right corner in portrait too (same 44x44 box). SAVE MAP / DISCARD are
  centred in the space left of it, so they move a little to the side; below 350 pt wide (iPhone SE class) they shrink a bit.
  Checked at 375x667 (iPhone 7), 320x568 and 667x375: no overlap.
- WebRTC mode: while there is no video the stage shows "Waiting for Video Feed" with running dots (native `WaitingFeedView`).
  The radar page draws nothing in WebRTC mode (its own `#wfeed` is permanently hidden, same in APK 0.1.13), the text comes
  from the native side in the APK (strings `Waiting for Video Feed` / `...` in its dex).
- Landscape with the map box on: the video is now laid out in the left 65 % and centred there; before it was centred on the
  whole stage and its right part sat under the map box.

## 0.1.20
- Fullscreen map: the `<` button is now a real 44x44 button, the same box as the arrow / track / phone-GPS buttons, and no
  longer part of the SAVE MAP / DISCARD bar. Portrait: next in the right-hand button column (below the phone-GPS button).
  Landscape: bottom-right corner. It also gets the pressed highlight now (`bBk` was missing from the press list).
- Menu, About and QR pages: pinch zoom and double-tap zoom are off (viewport `user-scalable=no`, `touch-action`, native
  pinch recogniser disabled, `gesture*` events cancelled).
- Press highlight on every button like the APK (Android WebView flashes `rgba(51,181,229,.4)` on tappable elements): new
  `PressFX.swift` user script records every element that gets a `click` listener and tints the pressed one while the finger is
  down (iOS shows nothing for click-listener `div`s and ignores `:active` without a touch listener). Disabled buttons
  (`.dis` / `.off`) stay unlit, as in the APK.

## 0.1.19
- Map: fullscreen map has a `<` button in the same row as SAVE MAP / DISCARD. It leaves the fullscreen map and goes back
  to the main menu (also when the map was opened from the fullscreen video).
- Video: double-tap the live video -> fullscreen live video (header, lower panel and status bar hidden, phone turned to
  landscape on iOS 16+); double-tap again -> back to the main menu. Same behaviour as APK 0.1.13 (`GvrDbl`).
  The map box on the right 35 % of the stage keeps its own double-tap (opens the fullscreen map).
- Header bar: double-tap no longer hides / shows it (APK 0.1.13 uses it for fullscreen). In landscape, after the "up"
  button hides the bar, touching or dragging on the video shows a chevron for 3 s; tap it to bring the bar back (APK `GvrArrow`).
- `docs/APK-GAP-0.1.13.md`: what APK 0.1.13 still has that this port does not.

## 0.1.18
- USB: FOUND THE CAUSE of the garbled / green picture. The goggles carry the H.264 video in wrapper frames with magic
  `55 CC 4A 57` (header `55 CC 4A 57 | len16 | 00 00`, up to 4096 payload bytes), next to the DUML frames
  (`55 CC 49 57`). The demux only knew `49`, so every video chunk's 8-byte header (full of zero bytes) was fed into the
  H.264 stream every ~4 KB: the picture broke after the first ~8 %, and the zeros produced false NAL start codes.
  `StreamDemux` now unwraps `4A` frames as video. `tools/test_demux.py` has a test for exactly this layout.

## 0.1.17
- Log: wrapper boundaries INSIDE the video (`boundary#12/vN`, bytes just before / after the wrapper) and the bytes around
  every false NAL start code (`h264: strange NAL ...`). The 0.1.16 log showed ~1 false start code per 250 wrapper frames,
  which points at extra bytes next to the wrapper frames; these lines show what those bytes are.
- H.264: SPS larger than 128 B / PPS larger than 64 B are ignored (a 51 KB "SPS" was seen: a false start code).

## 0.1.16
- USB diagnostics for the garbled / green picture: `RawCapture` saves the first 8 MB of the logiclink pipe
  (`GoggleViewR-raw-*.bin`) and the first 6 MB of what the decoder receives (`GoggleViewR-video-*.h264`) into
  Documents (Files app). Play the .h264 in VLC / ffplay on a PC: garbled there too = the byte stream is damaged,
  clean there = the phone's decode path is at fault.
- Log: bytes around the first 12 wrapper frames (`boundary#N`), strange NAL count and picture sizes (avg / max / last IDR).
- Accessory streams are scheduled in the `common` run-loop modes so touching or scrolling the UI no longer pauses USB reads.

## 0.1.15
- Map: the "Map Overlay" switch now behaves like the APK (`GvMap`): the map is hidden while the switch is Off (it was
  always visible as a floating box), when On it is a box over the right 35 % of the video stage (portrait: only while a
  video feed exists), OPEN = fullscreen. The switch state is remembered (`map_split`).
- Background: new `KeepAlive` (silent, mix-with-others audio loop) so the `audio` background mode really keeps the goggles
  link and the RTMP / WebRTC streaming alive with the screen locked, as DJI Fly does.
- Permissions aligned with DJI Fly 1.16.0: accessory protocols in Fly's order (`video`, `protocol`, `common`, `logiclink`;
  `com.dji.fly` removed), background modes `audio` + `bluetooth-central` + `external-accessory`, Bluetooth usage strings,
  `arm64` device capability.

## 0.1.14
- USB: new `StreamDemux` - removes the `55 CC 49 57` logiclink wrapper frames and CRC-valid DUML frames from the video bytes
  (they were being fed into the H.264 parser). DUML now reaches `DumlProbe` as complete frames.
- H.264: slices of one picture are submitted to VideoToolbox as ONE sample (access-unit assembly) instead of one sample per slice.
- Decoder resets when the accessory drops; display-layer failure recovery no longer races the decode queue.
- Log: demux statistics, wrapper `kind` samples, decoder statistics every 5 s, end-of-stream details.
- CI: runs `tools/test_demux.py` before building.

## 0.1.13
- USB: `LiveviewTrigger` (hello packets + camera requests), all MFi protocols opened, video-channel detection, reconnect watchdog.

## 0.1.12
- Wi-Fi goggles receiver (`WifiRx`), WebRTC mode, RTMP scanner, map, QR/donate/update check.
