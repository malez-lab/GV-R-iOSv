# How the APK (0.1.13) detects the goggles model

Decompiled with apktool 2.10.0. Relevant classes: `mod.goggleview.i` (table + matching), `MainActivity.H0/I0/w0`, `h.k/q`.

| Step | APK | iOS |
|---|---|---|
| Table of 8 models, `[name, alias...]` | `i.a` (static) | `GogglesModel.table` |
| Accessory identity text, upper-cased, `contains(alias)` | `MainActivity.H0` + `i.b` | `GogglesModel.fromAccessory` |
| DUML byte scan, case-insensitive alias match, first position wins | `h.k` -> `i.a([B,I,I)` | `GogglesModel.fromBytes` (called from `onAux`) |
| Model changed -> store | `h.q` -> `MainActivity.G` sets field `K` | `gogglesModel` in the view model |
| Label | `I0`: `"Source: " + (K or "DJI Goggles")` | `usbSource` in `tick()` |
| Link closed | `K = null` | `onReset` sets `gogglesModel = nil` |

Aliases per model: Goggles 3 `ZV902`, `GOGGLES 3`, `GOGGLES3`; Integra `ZV901`, `INTEGRA`; Goggles 2 `ZV900`, `GOGGLES 2`, `GOGGLES2`;
Goggles N3 `ZV300`, `GOGGLES N3`, `GOGGLESN3`; FPV V2 `GP150`, `FPV GOGGLES V2`, `GOGGLES V2`; FPV V1 `GL150`, `FPV GOGGLES V1`, `GOGGLES V1`;
FPV Racer `GL170`, `FPV RACER`; Racing Edition `GL811`, `RACING EDITION`.

Not verified on a device: what the iOS accessory reports for each model. If its strings carry no alias, the DUML scan is what sets the name.
Check "Save log" for `usb: goggles model from accessory/DUML = ...`.
