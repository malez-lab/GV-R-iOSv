# iOS RTMP Scanner -> GoggleView Android RTMP Server (camera settings + GPS)

Checked against GoggleView Android 0.3.6 (`mod.goggleview.RtmpIn`, port 4321). Besides the H.264 video, the iOS
**RTMP Scanner** (`RtmpClient.swift`) publishes two AMF0 data messages (RTMP message type 18, on the publish stream):

| Message | Payload (AMF string) | When | Android side |
|---|---|---|---|
| `onGvCam` | `Resolution: 3840x2160 30fps` `\n` `ISO: Auto (400)` `\n` `Shutter: Auto (1/500)` | once a second, only when the goggles have answered the camera requests | `RtmpIn.Conn.cam` -> `MainActivity.rtmpCam` -> `Lens.camText` (16:9 / 4:3 from the first line) and the CAMERA SETTINGS box: line 1 resolution, line 2 ISO, line 3 shutter. Shown while fresh (< 5 s), otherwise Android shows its own values |
| `onGvGps` | `lat,lon,count` (7 decimals, drone position from the goggles' OSD) | when it changes, at most 4 per second, only when a position exists | `DumlProbe.remote` -> `lat` / `lon` -> map overlay |

Log lines (Save log): `rtmp: onGvCam sent: ...`, `rtmp: onGvGps sent #n: ...`, the `client stats` line with the number of
`onGvCam` / `onGvGps` messages, and `no camera settings yet` / `no drone GPS position yet` when there is nothing to send
8 s after connecting.

`python3 tools/test_rtmp_cam_gps.py` feeds the exact bytes the iOS sender writes through a port of the Android receiver.
