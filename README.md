# Lensmote

Remote control and field monitor for the Sony ZV-E10, built with Flutter.

![Lensmote in portrait and landscape](docs/monitor.png)

## Why

I got annoyed that Sony wouldn't let the ZV-E10 connect to their new remote app, and the old one felt awful to use, so I built my own. It talks directly to the camera over USB-C or Wi-Fi using Sony's PC Remote protocol. No Sony account, no ads, no internet connection.

## What it does

- Live view over USB-C or Wi-Fi (tested up to 25 fps on the ZV-E10)
- Focus peaking, zebra (60-100%), false color, RGB histogram, grid, aspect ratio frame guides, mirror mode, and S-Log3 to Rec.709 preview
- Camera settings: shutter, aperture, ISO, exposure comp, white balance, focus mode, drive mode, Picture Profile, movie format, and whatever else the camera exposes
- Touch controls: tap to focus, drag up/down for exposure, pinch (or W/T) to zoom, volume buttons for shutter/REC
- Portrait and landscape layout with an on-screen rotate toggle that works even if system rotation is locked
- Photo gallery for stills sent from the camera (saved to your phone's gallery too)
- Bluetooth remote mode for shutter, REC, focus, and zoom when you don't need live view
- Demo mode so you can try the UI without a camera
- 6 languages: English, German, Spanish, French, Italian, Portuguese

## Camera setup (USB-C)

USB-C has the lowest latency. On the ZV-E10:

1. `MENU` → Network → Smartphone Connect → Smartphone Connection: **Off**
2. `MENU` → Network → PC Remote Function → PC Remote: **On**
3. Same menu, PC Remote Cnct Method: **USB**
4. Plug the camera into your phone with a USB-C data cable and open Lensmote

Note: a lot of USB-C charging cables don't carry data. If the phone doesn't see the camera, try the cable that came with the camera.

| Mode | Live view | Settings | Shutter / REC | Notes |
|---|---|---|---|---|
| USB-C | Yes | Yes | Yes | Lowest latency. Start here. |
| Wi-Fi | Yes | Yes | Yes | No cable, slightly more delay. |
| Bluetooth | No | No | Yes | Sony only allows button presses over Bluetooth. |

Wi-Fi and Bluetooth setup, monitor controls, and troubleshooting are in the [User Guide](docs/guide.md).

## What has actually been tested

I only own a Sony ZV-E10 and an Android phone, so a lot of combinations haven't been tried on real hardware yet:

| Target | Status |
|---|---|
| Sony ZV-E10 + Android (USB-C) | Works |
| Sony ZV-E10 + Android (Wi-Fi) | Works (up to 25 fps) |
| Bluetooth remote | Written from protocol notes, not tested on a real camera |
| Zoom | Only tested in Demo Mode |
| macOS | Builds and opens, not tested with a camera |
| iOS / iPadOS | Builds in CI, not tested on a device |
| Other Sony cameras | Untested, might work if they support PC Remote |

If you try it on another Sony body or device, sending a [camera report](CONTRIBUTING.md#report-your-camera) from inside the app helps a lot.

## Build and run

Needs [Flutter](https://docs.flutter.dev/get-started/install) 3.44 or newer (Android 10+, iOS 16+, macOS 12+). There are no third-party Dart packages, so `flutter pub get` only pulls Flutter itself.

```bash
flutter pub get
flutter run
```

To try the UI in Chrome without a phone or camera:

```bash
flutter run -d chrome
```

More build details (JDK version, iOS signing, tests, tracing) are in [docs/building.md](docs/building.md).

## Docs

- [docs/guide.md](docs/guide.md): camera setup, controls, monitoring tools, troubleshooting
- [docs/building.md](docs/building.md): building for Android, iOS, macOS, running tests
- [docs/how-it-works.md](docs/how-it-works.md): architecture, latency notes, Sony PTP protocol details
- [CONTRIBUTING.md](CONTRIBUTING.md): camera reports, translations, code guidelines
- [CHANGELOG.md](CHANGELOG.md): what's in each version

## Privacy

It only talks to your camera. Nothing is collected or sent anywhere. Android lists the internet permission because opening local TCP sockets to the camera's Wi-Fi requires it.

## Credits

Protocol details came from [libgphoto2](https://github.com/gphoto/libgphoto2), [freemote](https://github.com/coral/freemote), [furble](https://github.com/gkoh/furble), and [Greg Leeds](https://gregleeds.com/reverse-engineering-sony-camera-bluetooth/). All code here was written from scratch.

## License

[MIT](LICENSE). Roboto Condensed has its own [license](assets/fonts/RobotoCondensed_LICENSE.txt).

Not affiliated with Sony. Sony is a trademark of Sony Group Corporation.
