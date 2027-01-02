# Changelog

> The app version (`MARKETING_VERSION` in `project.yml`) is **0.1.21**. The entries below keep their own numbering (the newest is 0.1.90).

## 0.1.95
(app version stays 0.1.21)
- App opened in landscape: the video area starts at 100 %, then the map slides in (after the TV power-on in WebRTC mode).
- Leaving fullscreen video with the floating map on: the map no longer shows small for a moment.
Not compiled or tested on hardware.

## 0.1.94
(app version stays 0.1.21)
- Landscape to portrait without a video feed: no more fade. The map stays visible while the phone turns, then slides out to the right.
Not compiled or tested on hardware.

## 0.1.93
(app version stays 0.1.21)
- Landscape to portrait with a video feed: the map box no longer slides out to the right. Only the portrait map slides in.
- Landscape to portrait without a video feed: the slide out is smoother (short fade in, then a longer 0.7 s glide).
Not compiled or tested on hardware.

## 0.1.92
(app version 0.1.21)
- Fullscreen map: new button under the zoom buttons that opens the last aircraft position in Apple Maps.
- Fullscreen video, floating map: the zoom buttons hide 3 s after the last touch.
- Flight Data: press highlight on "<" and SYNC.
- About: "for streaming DJI Goggles through RTMP or WebRTC".
- Map Overlay off: the small floating map no longer flashes while the box slides out.
- About "< Back": press highlight on the text only.
- Landscape to portrait: the map box slides out to the right, aligned with the video feed area.
- Fullscreen map: the replay clock shows during the 5 s first play of a path.
Not compiled or tested on hardware.

## 0.1.91
(app version 0.1.20) - matched to Android 0.1.20
- Fullscreen video: new Map Overlay button between "4:3 to 16:9" and the lock. It shows a floating map in the top left corner: always centred on the aircraft, 45% transparent, not movable or resizable, no arrow / path / transparency buttons, no map credit on this box.
- Double tap on the floating map: the fullscreen video ends and the full map opens. Closing it returns to the normal screen.
- Fullscreen video, 16:9 zoom: the picture may use the whole screen width.
- Bitrate: new icon, label on the icon's bottom line; the grey texts sit a bit lower.
- Fullscreen video: swipe from left to right to go back to the main menu.
- RTMP Scanner: the Port button is always shown (no more tapping "No server"), greyed out like Rescan while the scanner is off.
- About: new description text.
- Fix: with the floating map on, a double tap on the live video did nothing (the map's web view covered the whole screen). It is now only as big as the map box.
Not compiled or tested on hardware.

## 0.1.90
(app version 0.1.19) - map behaviour matched to Android 0.1.19
- SAVED stays until DISCARD: live GPS no longer drops the saved state after 5 s at another position.
- DISCARD is only active while SAVED (it no longer cancels a flight-log preview).
- Flight log added while SAVED: it replaces the saved map and is saved right away.
- Map tiles are redrawn after a rotation / resize (fresh layer over the old one, no flicker).
- Portrait: the map slides once, with the video feed (no second slide).
- Log map page: lines stay correct during zoom.
- No "No video to save yet" pop-up on SAVE MAP (it is only written to the log).
Not compiled or tested on hardware.

## 0.1.89
(app version stays 0.1.18)
- The up arrow (hide bar) fades away when turning to portrait and fades back in when turning to landscape.
Not compiled or tested on hardware.

## 0.1.88
(app version stays 0.1.18)
- Rotating the phone: the map no longer shows for a moment during the turn; it slides in after it (both directions).
- RTMP Scanner mode: the Map Overlay box is hidden, also in landscape. It slides back in WebRTC mode.
- Text keeps the same size in landscape as in portrait.
Not compiled or tested on hardware.

## 0.1.87
(app version stays 0.1.18)
- Bitrate and Map Overlay icons and texts are aligned with each other.
Not compiled or tested on hardware.

## 0.1.86
(app version stays 0.1.18)
- App opened in WebRTC mode with the map on: TV power-on first, then the map slides in.
Not compiled or tested on hardware.

## 0.1.85
(app version stays 0.1.18)
- Switching to WebRTC with the map on: the map slides in after the TV power-on has finished.
Not compiled or tested on hardware.

## 0.1.84
(app version stays 0.1.18)
- The replayed map slide starts after the rotation has finished, with no jump before it.
Not compiled or tested on hardware.

## 0.1.83
(app version stays 0.1.18)
- Map Overlay already on: the map slides in again when switching to WebRTC and when turning to landscape.
Not compiled or tested on hardware.

## 0.1.82
(app version stays 0.1.18)
- The mode option hangs below the bar, over the video; the bar keeps its short height.
Not compiled or tested on hardware.

## 0.1.81
(app version stays 0.1.18)
- The mode option opens under the title again, sized to fit the shorter bar.
Not compiled or tested on hardware.

## 0.1.80
(app version stays 0.1.18)
- Landscape with Map Overlay: video 65 % / map 35 %, the video centred in its own 65 % (replaces 0.1.79's covering map).
Not compiled or tested on hardware.

## 0.1.79
(app version stays 0.1.18)
- Map Overlay in landscape: the video stays centred at full size; the map slides over its right side.
- New icon left of "Bitrate".
Not compiled or tested on hardware.

## 0.1.78
(app version stays 0.1.18)
- Map Overlay switch: the map comes down from under the feed (portrait) or slides in from the right while the feed
  narrows (landscape), and leaves the same way.
- Icon left of "Bitrate".
Not compiled or tested on hardware.

## 0.1.77
(app version stays 0.1.18)
- Lower top bar (64 instead of 100). The mode list opens over the title so it still fits.
- Landscape: the bar slides up / down and the video and map area grows / shrinks with it.
Not compiled or tested on hardware.

## 0.1.76
(app version 0.1.18)
- Background of the app, main menu, About and flight data pages is #241d17.
- The mode dropdown triangle lights up white while pressed.
- Icon left of "Map Overlay".
Not compiled or tested on hardware.

## 0.1.75
(app version stays 0.1.17)
- Switching to WebRTC: the live feed area powers on like an old TV. Back to RTMP Scanner: it powers off.
- RTMP Scanner starts with a 3 s build-up: rings one at a time from the outside, then the cross towards the centre.
- On app start, the effect of the current mode plays.
Not compiled or tested on hardware.

## 0.1.74
(app version stays 0.1.17)
- Fullscreen video turns between landscape and reverse landscape also with Portrait Orientation Lock on (motion
  sensor). The fullscreen lock button still holds the current side.
Not compiled or tested on hardware.

## 0.1.73
(app version stays 0.1.17)
- 0.1.72 did not turn the screen back: forcing the rotation can overwrite the phone orientation it read. Leaving
  fullscreen video now restores what the screen showed before entering it.
- The log gets `rotate:` lines (orientation: 1 portrait, 3 / 4 landscape).
Not compiled or tested on hardware.

## 0.1.72
(app version stays 0.1.17)
- Leaving fullscreen video with the phone held upright turns the screen back to portrait (it stayed in landscape).
  Held in landscape, the screen stays in landscape.
Not compiled or tested on hardware.

## 0.1.71
(app version stays 0.1.17)
- Pages (About, fullscreen map from OPEN, Flight Data, flight log map) slide in from the right; Back slides them out to
  the right.
- Double-tap fullscreen (live video and map) grows in from far away; leaving fullscreen video shrinks away.
- Pop ups (Check updates, discard warning, messages, Donate, WebRTC QR, replay) grow in from far away. Check updates has
  rounder corners. Messages, Donate and QR are now in-app cards instead of iOS alerts / sheets.
- Smoother switches (RTMP Scanner / WebRTC and Map Overlay): they move as soon as they are tapped, with an eased knob.
- Exit: the screen is pulled into the Exit button like cloth before the app closes.
- Leaving fullscreen video: the shrink-away runs before the screen turns, so the rotation no longer cuts it off.
  The rotation code itself is unchanged.
Not compiled or tested on hardware.

## 0.1.70
(app version stays 0.1.17) - from Android GoggleView R v0.1.17
- Map: a position update no longer repaints the lines in the middle of a double-tap or button zoom (blue line fix). Live map only; the flight log map preview is unchanged.
- The RTMP Scanner / WebRTC option opens and closes with the slide / fade animation.
- About: Check updates. Compares the installed version with the latest GitHub release and says if a newer one exists. GitHub only; nothing is downloaded or installed. When a newer one exists, CHECK GITHUB opens the releases page in Safari.

## 0.1.69
(app version 0.1.17) - port of Android GoggleView R v0.1.17
- Fullscreen map: path replay slider at the top (plays once for a loaded flight path), START / END labels.
- DISCARD: a path from a flight log or saved map is erased when a new live position arrives.
- Map Overlay switched on jumps to the newest position. Paths redraw while pinching. New colours for the "Map tiles
  unavailable" and offline-map lines.
- Phone position: only while the map is fullscreen; compass follows the screen orientation and updates as it changes,
  the dot turns smoothly.
- Flight records carry the time of every position (kept with SAVE MAP).
- Flight Data: SYNC is disabled while busy; an incomplete or failed sync starts again by itself.
- The iOS map "<" buttons and iOS offline detection are unchanged.
Map pages checked in headless Chromium. Swift not compiled or tested on hardware.

## 0.1.68
(app version 0.1.16)
- Tapping anywhere outside the ▼ list closes it, including on the other panels.
- A ▼ left of the scanner title; tapping the title or ▼ offers the other mode (WebRTC / RTMP Scanner). This replaces the 5-tap switch on the title.
- Camera Settings resolution shows 4K, 2.7K, 1080p or 720p. The Live Stream size is unchanged.
- Background #0f0f0f on the main screen, About page and Flight Data list.
- Rounder QR pop ups.

## 0.1.67
(app version stays 0.1.15)
- Replay Before Loss popup: the time under the picture ("0:23 / 0:30") is no longer cut off.

## 0.1.66
(app version stays 0.1.15)
- Flight Data: the status text and spinner under the title are white.
- Flight keys from DJI are fetched right after a sync and saved on the phone, so a flight seen once with internet opens offline.

## 0.1.65
(app version stays 0.1.15)
- Offline map: the internet is checked every 10 s, so the map switches even when no new tiles are requested or old ones come from cache.
- Flight Data list: swipe left to right to go back to the fullscreen map.

## 0.1.64
(app version stays 0.1.15)
- Fullscreen map: the "Map tiles unavailable" and offline-map lines are now as thin as the map credit; SAVE MAP / DISCARD / `<` moved down to sit just above it.

## 0.1.63
(app version stays 0.1.15)
- Landscape fullscreen map: flights and replay buttons moved up so the replay button does not overlap `<`.

## 0.1.62
(app version stays 0.1.15)
- Fullscreen map: the "Map tiles unavailable" line covers the map credit at the bottom; SAVE MAP / DISCARD / `<` sit just above it.

## 0.1.61
(app version stays 0.1.15)
- Fullscreen map: SAVE MAP / DISCARD / `<` are back in one row as before, raised above the "Map tiles unavailable" line.
- The down arrow no longer appears on the About page (landscape, head bar hidden), like the APK.
- Flight Data list and goggles-log map hide the status bar (APK fullscreen theme).

## 0.1.60
(app version stays 0.1.15)
- **Fullscreen map = the Android page.** `gvmap.html` is the APK's page again (flights button and replay button in the right-hand
  column, SAVE MAP / DISCARD centred, "Loading..." overlay). Only iOS additions: the `<` button (bottom right) and `gvRelayout`.
- **ADD FOR SAVE MAP** on the goggles-log map (`gvflight.html`): the track moves to the live map and stays there until SAVE MAP or
  DISCARD. `<` sits in the same row, above the banner.
- **Flight Data list = the Android screen**: same header, status line and cards (date, aircraft, duration, distance, max height);
  cards appear after all records are read.
Pages checked in headless Chromium (375x627, 320x548, 667x375). Swift not compiled or tested on hardware.

## 0.1.59
(app version stays 0.1.15)
- **Flight records now open on the map.** The Android build (`GoggleViewR_v0_1_15_5_.apk`, decompiled with apktool 3.0.3 + jadx) already
  reads these records: `mod.gvflights.FlightLog` / `DjiApi`. Ported to Swift as `FlightLog.swift`: format 13 / 14 header, XOR
  keystream (CRC-64), key blobs -> DJI Open API (`dev.dji.com/openapi/v1/flight-records/keychains`, `Api-Key`) -> AES-256-CBC with a
  chained IV -> GPS track. The DJI API key from the Android app is built in (`DjiApiKey.builtin`).
- Tapping a flight in the list now shows `Reading the flight record...` / `Getting the flight key from DJI...` / `Decoding the track...`
  and opens the map, or says why not (no internet, key rejected 403, version < 13, no GPS positions...). Needs internet on the phone.
- **Log map page = `gvflight.html`** from the APK (live map page without the SAVE MAP / DISCARD / Replay bar, banner `THIS FLIGHT IS
  FROM THE GOGGLES LOGS`, `gvFit()`), with only a `<` back button added (bottom-right like the live map's; the banner stops left of it).
  It replaces the flight mode I had added to `gvmap.html`, which is back to the plain live map + the new flights button.
- As in the Android app: the file path is requested with `//` folded to `/`, and the newest 3 records are chosen by file name.
- Reader hardened: every byte read is bounds-checked (a damaged file gives an error, not a crash), and no key set from DJI = no track
  (the encrypted position records would only be noise).
- `tools/test_flightlog.py`: generates a version-13 record (scrambled records, AES-CBC chain, key-set switch); the APK's own Java reader
  decodes the same bytes to the same 40 positions and builds the same key request (golden string in the test). Runs in CI.
Not tested on hardware.

## 0.1.58
(app version stays 0.1.15)
- **Launcher name**: `GoggleView R` (`CFBundleDisplayName`; the product / bundle name stays `GoggleViewR` so nothing in the build changes).
- **Goggles flights, sync fix #4**: the log of the previous build (`GoggleViewR-log-20261222-204718.txt`) showed the scan answer
  working (`scan /blackbox/flight_record/ -> /blackbox/info/list.json`) and the goggles starting to send `list.json` - as one
  container of 6553 B holding 7 chunk frames, but cut into wrapper frames of 4096 B. The first wrapper frame has the 24-byte header
  and 4072 B, the next one (2481 B, visible in the log as `tRecord_2026-12-17_...`) carries the rest with no header. The previous build
  rejected the incomplete first part (`alt layout message not understood`), never acked a chunk, and the goggles gave up
  (`rx 5D>02 type=40 id=2A 09 02 00 00 00`, then the app's 10 s timeout). Now `StreamDemux` reassembles a container across wrapper
  frames and `DumlMsg.altFrames` unpacks every DUML frame in it, so the chunks reach the normal state machine (acks, MD5 check).
  `tools/test_goggles_files.py` models it with the log's numbers (7 chunk frames, 6577 B cut as 4096 + 2481).
Not tested on hardware.

## 0.1.57
(app version stays 0.1.15)
- **CI**: a build failed with `The job was not acquired by Runner of type hosted even after multiple attempts` / `Internal server error`
  (GitHub had no free `macos-15` arm64 machine - not a code error, the job never started). The workflow now has a runner choice for
  manual runs (Actions > Build unsigned IPA > Run workflow): `macos-15` (default, also used on push), `macos-15-intel`, `macos-26`,
  `macos-26-intel`. The Intel labels use a different machine pool. `macos-14` is not offered: GitHub retired it on 2026-11-02.
  Also `timeout-minutes: 60` so a stuck job is cancelled.

## 0.1.56
(app version stays 0.1.15)
- **WebRTC address QR pop up now looks exactly like the Donate pop up** (`QrDialog`, same structure as `DonateView`): headline title,
  the QR on a white padded rounded card, the address and hint as footnotes, and the plain **Close** button. The QR is drawn natively
  (CoreImage) instead of in a web view.
- **Goggles flights, sync fix #3**: the log of the previous build (`GoggleViewR-log-20261222-165437.txt`) showed the goggles *did* answer
  the directory scan - `rx(alt) 5D>02 type=C0 id=2A len=39 552704155d02...` - but the client reported "refused (code 85)". Reason: the
  24-byte `21 12 AD DE` container holds a **complete DUML frame** (it starts with `55`), and the first version read that `0x55` as the
  status byte. `DumlMsg(alt:)` now unwraps the embedded frame, so the scan answer is `00 18 /blackbox/info/list.json` as expected.
  `tools/test_goggles_files.py` decodes the real sample (CRCs, addresses, path).
Not tested on hardware.

## 0.1.55
(app version stays 0.1.15)
- **WebRTC address QR pop up**: a **Close** button above the QR (`QrSheet`); the sheet could only be swiped away before.
- **Stats source**: the goggles model is shown as `Source: <model>` as soon as the goggles are detected (accessory open or model
  known), even with no live video. It was `Source: None` until video flowed. The generic name is shown until the DUML identity
  gives the exact model (e.g. `DJI Goggles 3`).
- **Goggles flights, sync fix #2**: the log of the previous build (`GoggleViewR-log-20261222-142327.txt`) showed the export command
  answered (`rx 5D>02 type=C0 id=EA`) but every directory scan timing out - while one 63-byte non-DUML wrapper payload arrived
  24 ms after each scan. It is the goggles' answer in a second message layout (`21 12 AD DE ...`: from `0x5D`, to `0x02`, seq `0x2702`
  = the scan's seq, type `C0`, id `2A`), which the client ignored. It is now decoded (`StreamDemux.onDuss`, `DumlMsg(alt:)`) and runs through
  the same state machine; the scan answer also falls back to the first `/...` string in the payload. The first 12 such messages are
  logged in full (`flights: rx alt layout ...`) in case the layout differs for file data. See `docs/GOGGLES-FLIGHTS.md`.
Not tested on hardware.

## 0.1.54
**Goggles flights: fix for "The goggles stopped answering"** (app version stays 0.1.15). The app log of a real run
(`GoggleViewR-log-20261222-135829.txt`) showed the MFi link up and DUML flowing, but the export command never got an answer.
Cause: the export / file requests were sent as `0x0A` (the PC address of the USB captures, which went over the raw USB bulk
interface), while on the iPhone's `com.dji.logiclink` link every packet that works is sent as `0x02` (mobile app) and the
goggles push to `0x02`. So the answer went to the wrong port, or the request was ignored.
- The export command is now sent as `0x02` first, then as `0x0A` (3 s each); the address that is answered is used for the
  scan and the file reads. The receiver stays `0x5D`.
- New log lines (Save log): `flights: export enter, src=.. dst=..`, `flights: rx <src>><dst> type set id payload` for the first
  30 export / file-service frames, and - when nothing answers - `no answer ... DUML frames seen: <src>><dst> s<set> i<id> xN ...`
  (a summary of every DUML frame the goggles sent), so a failed run shows what the goggles use on this link.
Not tested on hardware.

## 0.1.53
**Goggles flights now read the flight records** (app version stays 0.1.15). A probe log of the goggles (`goggles_probe_*.txt`)
showed `/blackbox/flight_record/DJIFlightRecord_<date>_[<time>].txt` - 30 DJI-Fly-style flight records stored as plain files,
unlike the encrypted `LOGH` logs of 0.1.52. The Flight Data list now uses them:
- *Listing*: DUML `0xEA 0A 01 01` (export mode), then the directory scan `0x2A 06 <len> /blackbox/flight_record/` (falls back to
  scanning `/blackbox/`); the goggles answer with the path of a JSON listing (`target_path_list`) that is read with flag `00`.
  Nothing depends on `export_list.json` any more.
- *Rows*: the newest 3 records by modification time (listing times are UTC); start time from the file name (goggles clock, read
  in the phone's time zone), duration = end - start when it is under 12 h, size from the listing.
- *Pull*: flag `00` (the file as stored); if the goggles refuse it, flag `04` (encrypted export) is tried once. The MD5 of every
  file is still checked.
- *Format discovery*: the first 64 bytes of every pulled file go to the log (`flights: pulled ... header[64]=...`, see Save log),
  and the flight page shows the record's format version (byte 8). **Reading the track is not implemented yet** - the format of
  these files was not known; `GogglesFlightTrackDecoder.decode` is where the parser goes once a real file has been seen.
- `tools/test_goggles_files.py` now covers the scan request (golden frame from the capture) and the flight-record list rules.
Not tested on hardware.

## 0.1.52
**Goggles flights** (app version 0.1.15). New button under Replay in the fullscreen map (icon: circular arrows around a
location arrow, drawn as SVG in `gvmap.html`, shown only in the fullscreen map).
- *The button* opens a fullscreen **Flight Data** list (`GogglesFlightsView.swift`) and syncs with the goggles right away: it
  puts the goggles into export mode (DUML `0xEA`, payload `0A 01 01`), reads `export_list.json`, keeps the **last 3 flights**
  (`FLY-*.DAT` logs; the goggles' session logs `GFLY-*.DAT` when no per-flight log exists) and pulls those three logs
  (DUML file service `0x2A`, 976-byte chunks, acks, keep-alive `0A 01 05` once a second, MD5 of every file is checked).
  The SYNC button repeats it. Each row shows date / time, flight id, an estimated duration and the log size.
- *Tapping a flight* opens a second fullscreen map page (same `gvmap.html`, **flight mode**): no SAVE MAP, DISCARD, Replay or
  flights button, and a bottom line `THIS FLIGHT IS FROM THE GOGGLES LOGS`. It is a separate web view, so the live map,
  the saved map and the clip are untouched. `<` goes back to the list, `<` in the list goes back to the fullscreen map.
- *Erase on exit*: the pulled logs live in the app's tmp folder and are deleted by the Exit button, `applicationWillTerminate`
  and at the next start (if the app was killed).
- **Known limit:** the goggles hand the logs out only in DJI's encrypted export format (`LOGH` container, request flag `04`,
  names end in `.enc`). The app pulls and checks them but cannot read coordinates out of them, so the flight map opens with
  a note instead of a track. `GogglesFlightTrackDecoder` is the single place where a decoder would plug in.
- New: `GogglesFlights.swift` (client, parser, decoder, store), `GogglesFlightsView.swift`, `docs/GOGGLES-FLIGHTS.md`,
  `tools/test_goggles_files.py` (golden frames taken from a DJI Fly export capture; runs in CI).
- Changed: `AccessoryTransport` (`onDumlTap`, `sendDuml`, `hasLink`), `MapPanel` (flight mode, `flights` / `flightBack` bridge).
Not tested on hardware (no iPhone / goggles here); the framing is byte-identical to the captured DJI Fly frames.

## 0.1.51
**RTMP bitrate changes no longer blink, and WebRTC can be turned back on straight away** (app version 0.1.14).
Found in logs `GoggleViewR-log-20261220-185024.txt` and `...-185756.txt`:
- *RTMP, bitrate change between two values* (Auto drop, Apply, presets): the re-encoder is no longer stopped and
  rebuilt. `Transcoder.setKbps` changes AverageBitRate / DataRateLimits on the running VideoToolbox session, so there
  is no gap, no new SPS and no "sent AVC sequence header" line (before: ~0.9 s without picture on every change).
- *RTMP, original -> re-encoded* (first Auto drop, or choosing a bitrate): the original video keeps going until the
  re-encoder has produced its first keyframe (log: `re-encoder ready, switching the output to it`), then the output
  switches there. *Re-encoded -> original* switches at the next source keyframe (`switching back to the original video`).
  Receivers that re-initialise on an SPS change can still show one short hiccup at the switch, but not a ~1 s gap.
- *WebRTC off -> on*: the HTTP / WebSocket listener on port 8080 is no longer cancelled when WebRTC is switched off
  (a cancelled `NWListener` kept the port busy ~30 s even with `allowLocalEndpointReuse`). It stays bound, refuses
  connections while WebRTC is off, and is reused on the next start. This also removes the wait after a WebRTC bitrate
  change, which stops and restarts WebRTC.
- Not changed: the Auto drop itself (queue full -> 5000 kbps, then x0.75 down to 950, +10 % every 45 s), same as the APK.

## 0.1.50
**Camera settings + GPS to the Android RTMP Server: checked against GoggleView Android 0.3.6, plus log lines.**
The iOS RTMP Scanner already sent `onGvCam` (Resolution / ISO / Shutter) and `onGvGps` (drone position). Both message
formats were checked against the 0.3.6 receiver (`RtmpIn.cam` / `Lens.camText` / `DumlProbe.remote`) and match, so the
data format is unchanged. New:
- Save log now shows `onGvCam sent: ...` (whenever the text changes), `onGvGps sent #n: ...`, and the `client stats`
  line counts both messages.
- After 8 s without data the log says why nothing is sent: `no camera settings yet` (goggles have not answered) or
  `no drone GPS position yet`.
- `tools/test_rtmp_cam_gps.py` (iOS bytes -> port of the Android receiver) and `docs/RTMP-to-Android.md`.
Not tested on hardware (no iPhone / goggles / Android phone here).

## 0.1.49
**Exit button icon is thinner:** the white power symbol's stroke was reduced (ring 44 -> 22, bar 32 -> 22 in the 256 viewBox),
so the arc and the bar have the same, lighter weight. Size, position, colours and the red pressed state are unchanged.
`Web/rtmpc-panel.html` and `docs/exit-icon.svg` updated.

## 0.1.48
**"<" in the fullscreen map leaves the fullscreen and goes back to the main menu, as before** (the 0.1.46 / 0.1.47 "Back only
closes the popup" logic was removed). The replay popup closes together with it.
**The replay popup only exists in the fullscreen map:** it cannot be opened outside it, and it closes whenever the map leaves
fullscreen, by any route (`<`, Map Overlay switched off, ...).

## 0.1.47
**"<" in the fullscreen map with the replay popup open closed the popup AND went to the main menu** (0.1.46 did not fix it).
The page-side check was not enough, so the app now guards it itself: when the map reports "left fullscreen" while the replay
popup is open, only the popup is closed, the page is put back into fullscreen and the app state is not changed. The page also
writes `back: replayOpen=...` to the log, in case it still misbehaves.

## 0.1.46
**Back in the fullscreen map while the replay popup is open** closes only the popup. Before, the same tap also left the
fullscreen map and went to the main menu. Now the first Back closes the popup, the second Back leaves the map.
(`gvmap.html` `goBack` asks the app through `GVMap.replayOpen()` / `replayClose()`.)

## 0.1.45
**Replay popup: same UI as the APK.** The iOS-only export (share) button is gone. The bottom bar is now exactly the APK's:
play / pause icon, seek bar, `m:ss / m:ss`, and 26 pt kept free on the right for the resize grip in the bottom-right corner.
The drop shadow was removed too (the APK popup has none).

## 0.1.44
**Replay popup rebuilt from the APK's `RepPop`** (`ReplayView.swift`). The SwiftUI version could not be dragged or resized
(its drag was measured inside the box that was moving, so the movement cancelled itself) and sometimes left the screen
unresponsive. Now, like the APK's non-modal `Dialog` window:
- It is a floating native view on the app window. Touches outside the box go straight to the app below (map, buttons).
- Drag it by the **header or the picture**; resize it with the **grip in the bottom-right corner** (3 orange diagonal lines).
  Moves are computed from the fixed window, not from the box itself.
- APK limits: default `min(420, screen - 24)` x `min(300, screen - 24)` pt, centred; minimum 230 x 150; at least 56 pt of the
  width and the header stay on the screen; size and position are remembered between openings.
- Tap on the picture (or the play icon) = play / pause, `Tap to replay` when the clip ended, `Cannot play clip` on errors.
  Touching the seek bar pauses the clip and resumes it when released (APK behaviour). The export button (share sheet) stays.
- It closes when the map leaves fullscreen and when the saved map is discarded (APK `GvMapBridge.fs(false)`, `RepPop.cleanup`).

**WebRTC off now means completely off:**
- The libwebrtc factory (its threads, encoder / decoder factories) is created when WebRTC is switched on and released when it
  is switched off, like the APK's `peerConnectionFactory.dispose()`. libwebrtc's SSL state is released too.
- While WebRTC is off the goggles' NAL units are ignored (before, SPS / PPS still rebuilt a VideoToolbox decoder session on
  every picture group). When WebRTC is switched on mid-stream the current SPS / PPS are taken from `H264Pipeline`.
- Leaving WebRTC mode (the 5-tap switch back to RTMP Scanner) now switches WebRTC off; before it kept serving on :8080.

## 0.1.43
**Exit button is black and white:** black rounded square with a thin grey outline (like About) and a white power symbol.
While pressed it lights up red (`#FF1F1F`). Same size and position as 0.1.42. `docs/exit-icon.svg` / `.png` updated.

## 0.1.42
**Exit button redesigned** (lower panel, `Web/rtmpc-panel.html`; icon in `docs/exit-icon.svg` / `.png`):
- The round red icon is now a **rounded square** (same red power symbol, corner radius matches the About button).
- The square is **32 x 32 pt, the same height as About** (About and Log now have a fixed 32 pt height too).
- Exit is **pinned to the bottom-left corner** of the panel. About stays **centred** at the bottom; when the Log button
  is shown, About and Log are centred together as a pair, Exit stays in the corner.

## 0.1.41
**Exit button** (red power icon, left of About in the lower panel; icon in `docs/exit-icon.svg` / `.png`):
- Closes the app (APK `RepPop.exitClean`). If the map is **not SAVED**, the GPS positions (goggles `DumlProbe` and phone
  `PhoneLoc`) and the 28 s clip files (`GoggleView_replay_*.mp4`, also the ones in Files > GoggleViewR) are deleted first.
- If the map is **SAVED**, the saved map, its GPS position and the 28 s clip are kept.
- No confirmation question. The USB link and WebRTC are closed before the app exits.

## 0.1.40
**Replay popup looks like the APK's** (`RepPop.make`), no longer the iOS system player in a full-screen sheet:
- A floating box with an orange border over the app: header `REPLAY BEFORE LOSS` + close cross, the picture, and a bottom
  bar with play / pause, an orange seek bar, `m:ss / m:ss` and an export button (iOS share sheet; the APK saves to Downloads).
- Drag it by the header, resize it with the corner handle; position and size are remembered between openings (APK `lastX/Y/W/H`).
- Tap the picture = play / pause; when the clip ended it shows `Tap to replay`.
- Box proportions, header text size and colours are read from the APK's code but not measured against a real device.

## 0.1.39
**WebRTC could not be turned on again after turning it off** (log: `WebRTC failed: ... Address already in use`):
`NWListener.cancel()` frees port 8080 asynchronously and the listener had no address reuse, so starting right after a stop
lost the race and gave up. The port is now opened with `allowLocalEndpointReuse` and "address in use" is retried every
0.4 s (up to 10 times) while the switch stays in its busy state; switching off during the retries cancels them.

## 0.1.38
**Portrait map was black until fullscreen and back:** the map web view is 1 pt high and transparent while the map is off,
and WebKit did not re-layout / repaint it when it grew (Map Overlay on, or video appearing). New `ViewModel.nudgeMap()`
(layout pass + `resize` + `gvRelayout()` in `gvmap.html`, at 50 / 300 / 800 ms) runs whenever the map's size or visibility changes.

## 0.1.37
**Goggles model in Stats > Live Link > Source** (APK `mod.goggleview.i`, `MainActivity.H0` / `I0`):
- New `GogglesModel.swift`, a port of the APK model table (Goggles 3 / Integra / 2 / N3, FPV Goggles V1 / V2, FPV Racer,
  Racing Edition). The model is detected like the APK does: first from the MFi accessory identity (manufacturer, model,
  name, revisions), then from the DUML bytes the goggles send (case-insensitive alias scan); a DUML hit replaces the
  accessory one. Unknown model = `DJI Goggles`; the model is forgotten when the link drops.
- Connecting Goggles 3 over USB now shows `Source: DJI Goggles 3` (was `Source: DJI Goggles (USB)`). The Wi-Fi label
  `DJI Goggles 3 (Wi-Fi)` is unchanged.
- The status line `Opened com.dji.logiclink on DJI_GOGGLES (...)` is no longer shown (still written to the log).
- `tools/test_goggles_model.py` checks the alias table (also run in CI).

## 0.1.36
**Fullscreen video is landscape only** (APK `GvrDbl.toggle`: `setRequestedOrientation(6)`):
- Double-tap fullscreen used to stay in portrait, e.g. on iOS 15, where the old geometry request does not exist, and it
  could rotate back when the phone was held upright. Now an app delegate reports a landscape-only orientation mask while
  the video is fullscreen (iOS 16+: `requestGeometryUpdate`; iOS 15: the `orientation` key + `attemptRotationToDeviceOrientation`).
  Leaving fullscreen frees all orientations again.

**The two fullscreen-video buttons of the APK** (`GvrFsBtn`, `GvrFsIcon`, `a.a.mode`), top right of the video:
- **4:3 to 16:9** (13 pt bold, orange pill): fills a 16:9 box with the picture, cropping the edges (`resizeAspectFill`).
  Pressed again = whole picture. When the feed is already wide (over 14:9) three presses within 2 s show the APK's
  warning ("Live feed already in 16:9 ratio, turn off the Camera View Recording ...") with **FORCE IT**, which adds a 4/3 zoom.
- **Lock icon** (round, `lock_on.png` / `lock_off.png`): locks the phone to the landscape side it is in; again = both
  landscape sides (APK orientation 14 / 6).
- The bar shows when fullscreen starts, hides 3 s after the last press and comes back on any touch; colours as in the APK
  (idle 0xCCFF9800, active 0xFFE65100). Leaving fullscreen resets crop and lock.

**Radar:** the bright sweep line is gone, only the dim trailing glow is drawn.

## 0.1.35
**Portrait: the map is no longer split with the video** (APK 0.1.13 `GvrStack.pre` / `GvMap.sync`, `rtmpc-panel.html` `#mapslot`):
- With Map Overlay on in portrait, the video keeps the full width. The map is a full-width box right under the video,
  `min(video height, 30 % of the screen height)` high (APK `slot`), placed in the lower panel, which now keeps a spacer
  of that height free (`G.mapSlot()` was always 0 before).
- The map scrolls with the lower panel (APK: `translationY = 10 dp - lower.scrollY`) and is clipped so it never draws over
  the video or head bar. The map's top is aligned with the panel's real spacer position.
- Landscape is unchanged (map = right 35 % of the stage, video in the left 65 %), as is the fullscreen map.
- Untested on device: the exact top offset (APK 10 dp) is taken from the page's spacer instead.

## 0.1.34
**Rest of the APK's SAVE MAP behaviour** (APK 0.1.13 `GvMapBridge.live/hasClip/replay/unpin`, `GvRec.pin`):
- After SAVE MAP the **replay button** (film icon, left side of the fullscreen map) appears while the map is saved, a clip
  exists and the goggles picture is not live (APK: `hasClip() && savedMode && !live()`). It opens a replay popup
  (`ReplayView`: plays the clip, Close, Export through the iOS share sheet). Before, the button could never show.
- `live()` is now real: pictures arrived in the last 3 s and the map is not pinned by SAVE MAP (`GvRec.pin`).
  DISCARD / `unpin` clear the pin, as in the APK.
- If there is nothing to cut (map just opened, no keyframe yet) a message says so instead of silently doing nothing.
- A saved map's clip is found again after a restart (APK `purgeOnLaunch` keeps `clip.mp4` while a map is saved).
- Not ported: skipping the goggles' "no signal" picture in the clip (needs the Replay Before Loss detector,
  `GvScene` + `rbl_ref.bin`), and replay seek / loss-time handling of the full APK popup.

**Panel / status**
- The status line `USB rx[...] video=... trigger sent=... failed=...` is no longer shown (still written to the log).
- CAMERA SETTINGS shows `Resolutions: --`, `ISO: --`, `Shutter: --` until the goggles answer (panel only; the text sent
  over RTMP is unchanged).

## 0.1.33
**SAVE MAP also saves a 28 second clip**, like APK 0.1.13 (`GvMap.saveMap` -> `GvRec.onMap`, `GvRec.WINDOW_US` = 28 s):
- While the Map Overlay switch is on, the last 28 s of the goggles video (USB or Wi-Fi) are kept (`ClipRecorder`).
- Pressing SAVE MAP cuts them, starting on a keyframe, into `GoggleView_replay_yyyyMMdd_HHmmss.mp4` (the APK's file
  name), written without re-encoding. The APK exports to Downloads; here the file is in the app's Documents folder, so it
  shows up in the Files app under On My iPhone > GoggleViewR (file sharing was already enabled). A message at the bottom
  tells the name and length.
- DISCARD keeps the clip, as in the APK: pressing SAVE MAP again does not cut a second clip, it says the clip is already
  saved.
- Memory: the ring holds at most about 80 MB; at a very high bitrate the clip can be a little shorter than 28 s.
- Not part of this: Replay Before Loss (bRep button, replay popup, loss detection) - see `docs/APK-GAP-0.1.13.md`.

## 0.1.32
- Donate: the title reads "Support GoggleView R".
- No press highlight on the menu title (WebRTC / RTMP Scanner) and the server / status text under it (the 5-tap mode
  switch still works).
- WebRTC: when WebRTC is on and Apply (or Auto / a preset) changes the bitrate, WebRTC is switched off, and back on
  0.5 s later, so viewers reconnect and the stream runs at the new bitrate. Same value = nothing happens. The panel hint
  now says so (it used to say the bitrate applies when the next viewer connects).

## 0.1.31
- The "No MFi accessory connected. Plug the phone into the goggles." line is no longer shown in the status box (it is
  still written to the log). Other USB status lines are unchanged.
- About page: swipe from left to right (starting in the left half of the screen) goes back to the main menu, same as
  the Back button.

## 0.1.30
- Rotating to portrait now cancels the hidden head bar: back in landscape the bar is shown and the up arrow has to be
  tapped again.
- Hiding / showing the head bar nudges the video view, the map and the web panels to relayout (layout pass + `resize`
  event, twice) so the stage extends at once instead of only after a rotation. Not reproducible without a device: if it
  still happens, tell me what exactly stays small (video, map box, or the lower panel).

## 0.1.29
Head-bar arrows brought in line with APK 0.1.13 (decompiled `GvrArrow`, `GvrHide`, `GvrHome`, `rtmpc-panel.html`):
- **The up arrow now shows.** In the APK the head panel reads `G.isLand()` once when it loads (the activity is built per
  orientation). On iOS the panel lives across rotations and `isLand` is only filled in about half a second after launch,
  so the one-time check always saw portrait and the up arrow (hide the head bar) never appeared. The panel now follows the
  orientation: the arrow is visible in landscape and gone in portrait.
- **Down arrow (show the head bar) looks and moves like the APK**: 64x44 hollow orange chevron (#FFA400, 6.1 stroke with a
  2.1 cut-out), top centre, 11.5 pt below the top of the stage; slides 36 pt down while fading in (0.9 s, decelerate), stays
  2.5 s, slides back up while fading out (0.9 s, accelerate). Before: an SF Symbol on a dark capsule, shown for 3 s, no
  animation. While it slides in, another trigger is ignored (APK `state == 1`).
- **Trigger**: right after the up arrow is tapped, and when the head bar is hidden in landscape and a finger moves more than
  20 pt (|dx| + |dy|, like the APK) anywhere on the screen, over the web panels and the map too. Before: 12 pt, only on the
  video stage.
- Fullscreen video / fullscreen map hide the arrow at once (`GvrArrow.hideNow`); tapping it shows the head bar again.

## 0.1.28
Stats parity with APK 0.1.13 (the update check stays removed):
- **CAMERA SETTINGS box now shows the real camera state**, like the APK: `Resolution: 1920x1080 60fps`,
  `ISO: Auto (400)` / `ISO: 800`, `Shutter: Auto (1/500)` / `Shutter: 1/240`. Port of APK `a.g` (`CameraState.swift`),
  fed by the goggles' command-set-2 DUML messages 0x19 (resolution + fps), 0x1f (shutter mode), 0x29 (shutter),
  0x2b (ISO) and the full status block 0x81. Unknown values print `--`. The state is cleared when the link resets
  (APK `h.o()`). The same text goes to the RTMP data message, as in the APK.
  Before, the box only showed a DUML frame counter and the GPS position; the GPS line is gone from this box (the
  position is still sent to the map and to RTMP separately).
- **LIVE STREAM box uses the APK lines**: status, `Stream: WxH`, `Bitrate: x.x Mbps` and a new `FPS: x.x fps`
  (pictures shown per second over the last second; `--` without video).
- LIVE LINK box (Bitrate / FPS / Link / Source) and the WebRTC `#stats` overlay were already identical to the APK.
- New `tools/test_camera.py` (run by CI): builds DUML frames with CRCs and checks the exact strings.
- Not part of this build: Wi-Fi tuning panel and report, RTMP tuning, feature menu, Replay Before Loss, 4:3 to 16:9
  button (see `docs/APK-GAP-0.1.13.md`).

## 0.1.27
- About: the "Check updates" button is removed (button, its styling and script, and the native GitHub update check). The
  Donate button moves up into its place (same 26 px gap under the description).

## 0.1.26
Apply / Auto (bitrate) now behave like the APK:
- RTMP: every bitrate change is saved, also the ones Auto makes when the send queue overflows (APK `RtmpCli.setKbps`
  writes `rtmpcli_kbps` for every caller). After a restart the app resumes at the last value, even an auto-lowered one.
  Pressing Apply / Auto / a preset still ends an automatic adjustment right away.
- WebRTC: a new bitrate is no longer pushed to viewers that are already connected. In the APK `WebRtcGlue.tune()` runs only
  when a viewer connects, which is what the panel text says ("Bitrate applies when the next viewer connects").
- WebRTC: the panel shows Auto (0) whenever the saved maximum is the 2800 kbps default, so typing 2800 and pressing Apply
  reads as Auto, as in the APK (`wbr`).
- Checked and identical already: Apply / Auto / preset buttons and the 0.1 - 20 Mbps check are the same panel file; changing
  to the same value does nothing; Auto (0) sends the original video and restores its SPS/PPS; any change restarts the
  re-encoder and forces a keyframe.

## 0.1.25
Bitrate handling brought in line with the APK (decompiled 0.1.13: `RtmpAuto`, `RtmpCli$Tc`, `WebRtcGlue`):
- RTMP re-encoder (`Transcoder`): constant bitrate (data-rate limit kbps*1000/8 bytes per second), keyframe at least every
  1 s (APK `i-frame-interval 1`; was every 60 frames), frame rate measured from the source and 30 until measured (was a
  fixed 60), real capture timestamps instead of a fixed 60 fps clock, no B-frames, real time. Profile stays Main
  (the APK does not set one).
- RTMP: if the decoder or encoder cannot be created the app now falls back to the untouched video and Auto stops adjusting
  (APK `tcFailed`); choosing a bitrate again resets it.
- WebRTC: besides the maximum (2800 kbps default) and the 30 fps cap it now sets the minimum bitrate 950 kbps (lowered to the
  maximum if that is smaller), `scaleResolutionDownBy 1.0` and MAINTAIN_RESOLUTION, like `WebRtcGlue`.
- Unchanged on purpose: Auto's rules were already identical (3 s between changes, x3/4 down to 950 kbps, 5000 start /
  7000 cap from Auto, +10 % every 45 s). iOS still does not save the auto-lowered value (the APK does).

## 0.1.24
- Donate: removed the "Scan with any QRIS-enabled banking or wallet app." line under the QR code.
- About: the version text is now the project version (`v0.1.24`, read from Info.plist) instead of the hard-coded `v0.1.12`.
- About: tapping the version text (10 taps unlock the log button) no longer shows the press highlight.
- Log button: once unlocked it stays on after the app is closed and reopened. The panel used to start with the log state
  off and only receive the saved value half a second later, after the page had already checked it; the saved value is now
  injected before the page scripts run.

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
