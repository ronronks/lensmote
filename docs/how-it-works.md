# How Lensmote works

Notes on the code layout, latency, and Sony's PTP protocol, in case you want to change something or talk to a Sony camera from your own project.

## Overview

When **PC Remote** is enabled on a Sony camera, it speaks PTP (Picture Transfer Protocol) with Sony's own vendor opcodes. The same messages work over both USB and Wi-Fi (PTP/IP).

All of the Sony protocol lives in Dart with zero third-party packages. The Kotlin (Android) and Swift (Apple) code only moves raw bytes over USB or Bluetooth.

```mermaid
flowchart TD
    UI["UI Screens<br/>lib/ui"] --> App["Live View, Stats, Gallery, State<br/>lib/app"]
    App --> Sony["Sony Dialect & Property Catalog<br/>lib/sony"]
    Sony --> Queue["Priority Queue & PTP Wire Codec<br/>lib/ptp"]
    Queue --> USB["USB Transport<br/>Kotlin / Swift"]
    Queue --> WiFi["Wi-Fi PTP/IP<br/>Dart Sockets"]
    Queue --> Sim["Simulated ZV-E10<br/>Demo & Tests"]
    UI --> BLE["Bluetooth Remote<br/>lib/remote"]
```

## Folders

| Path | What's in it |
|---|---|
| `lib/ptp` | Little-endian PTP codecs, opcodes, and the 3-priority request queue |
| `lib/sony` | Session handshake, property decoding, quirk handling, value labels |
| `lib/transport` | USB, Wi-Fi (PTP/IP), and simulated camera behind one interface |
| `lib/remote` | Bluetooth LE remote protocol |
| `lib/app` | Live-view loop, cadence stats, gallery, preferences, session lifecycle |
| `lib/ui` | Screens, gestures, overlays |
| `lib/l10n` | Translations (6 languages) |
| `shaders` | Fragment shader for peaking, zebra, false color, and S-Log3 to Rec.709 |
| `android/app/src/main/kotlin` | Android USB bulk transfers, BLE, MediaStore gallery |
| `packages/lensmote_darwin` | Same bridge in Swift for iOS, iPadOS, macOS |
| `test` | Tests, plus real timing captures from a ZV-E10 in `test/data` |

`PtpTransport` (`lib/ptp/transport.dart`) separates Sony logic from byte transport. Everything above it knows about Sony; everything below it just moves bytes.

## Keeping latency low

1. **Drop old frames, never queue them.** While one JPEG is decoding, the next request is already out. If decoding falls behind, older frames get dropped immediately so delay doesn't pile up.
2. **One queue, three priorities.** The camera handles one command at a time. User actions (shutter, REC, focus) go first, settings second, live-view frames last. Pressing the shutter waits for at most one in-flight frame.
3. **Coalesce dial changes.** Turning a dial produces values faster than the camera accepts them. While one write is in flight, only the latest target value is kept.
4. **No widget rebuilds per frame.** New frames repaint one layer, and peaking/zebra/false color/S-Log3 run in `shaders/monitor.frag` on the GPU.
5. **Rate-limit settings reads.** Reading all properties pauses live view while the camera answers. Since the camera can fire bursts of change events, reads are throttled.

The ms number in the top bar measures request-to-ready-to-draw time inside the app. It doesn't include internal camera delay or display refresh latency, which software can't measure.

## Camera frame-rate detection

On the ZV-E10 I tested with, live view runs at 1 frame every 40 ms (25 fps) in normal light, and drops to ~12.5 fps in the dark in Auto or P.

`LiveStats` looks at frame arrival timestamps over the last 5 seconds and fits the camera's actual beat instead of assuming PAL or NTSC. That way it can tell when the camera itself slowed down vs. when the connection is lagging.

## Sony PTP protocol notes

Everything is little-endian.

### Handshake

| Step | Opcode | Parameters | Notes |
|---|---|---|---|
| 1 | `0x1002` (`OpenSession`) | `1` | Standard PTP open |
| 2 | `0x1001` (`GetDeviceInfo`) | (none) | Model and supported ops |
| 3 | `0x9201` (Sony connect) | `1, 0, 0` | Phase 1 |
| 4 | `0x9201` (Sony connect) | `2, 0, 0` | Phase 2 |
| 5 | `0x9202` (Sony ext. device info) | `300, 1` | Retry until it returns data |
| 6 | `0x9201` (Sony connect) | `3, 0, 0` | Phase 3, ready |

Step 5's response starts with the dialect version: `>= 300` is v3, below that is v2. The simulator speaks v2.

### Main operations and events

| Opcode | Use |
|---|---|
| `0x9209` | Read all settings and their currently allowed values |
| `0x9205` | Write a setting |
| `0x9207` | Virtual button press or dial step |
| `0x1009` (`GetObject`, `0xFFFFC002`) | Read current live-view frame (header + focus data + JPEG) |
| `0x1008` / `0x1009` (`0xFFFFC001`) | Read metadata and image bytes of a waiting photo |

| Event | Meaning |
|---|---|
| `0xC201` | A captured photo is ready to download |
| `0xC203` | Settings changed |

Property IDs are in `lib/sony/prop.dart`, names and values in `lib/sony/catalog.dart`.

### Camera quirks

- **Split properties on v2 cameras:** shutter, ISO, and exposure comp use two property codes (one holds the current value, another holds the allowed choices and accepts writes). `SonyCamera` merges them.
- **Aperture steps like a dial:** you can't jump straight to an f-stop, you have to step one click at a time.
- **Dropped first writes:** the camera occasionally ignores the first write, so changes are verified and retried once.
- **3-second warm-up:** right after connecting, the camera ignores shutter triggers for about 3 seconds.
- **Reading photos too early crashes the camera:** bit 15 of `0xD215` says the photo is actually finished. Reading `0xFFFFC001` before that bit flips can hang or crash the body.
- **Photo queue blocks shooting:** the camera won't take another photo until the waiting one is downloaded.
- **Hidden options:** some choices disappear depending on other settings (for example, RAW disappears while transfer size is set to 2 MP).

### Wi-Fi (PTP/IP)

Same PTP messages over TCP port `15740`, using two connections (commands/data and events). The app generates a random client GUID once and keeps it, since the camera ties pairing to that ID.

### Bluetooth LE

Separate, tiny protocol. Writes button codes to GATT characteristic `0xFF01` and listens for focus/REC notifications on `0xFF02`. Byte table is in `lib/remote/ble_remote.dart`.

## Restoring settings

In **Fast Wi-Fi** mode, Lensmote switches live view to light mode and (when saving to both card and phone) sets transfer size to 2 MP. It saves the original values on disk and puts them back on disconnect, or on the next connection if Wi-Fi drops. Anything you change yourself is left alone.

## The simulator

`lib/transport/simulator.dart` emulates a ZV-E10 at the byte level, including the quirks above. Both Demo Mode and the tests run against it, so they exercise the same protocol code as a real camera.

## Known limits

- Videos stay on the SD card (PC Remote doesn't expose video files).
- The camera decides which settings can be changed in each mode.
- The camera doesn't report its menu language over PTP, so the app follows your phone's language.
- Some Creative Styles still show as numbers until confirmed on real cameras.
