# User Guide

- [Camera setup](#camera-setup)
- [Using the monitor](#using-the-monitor)
- [Photos and gallery](#photos-and-gallery)
- [Live view speed](#live-view-speed)
- [Troubleshooting](#troubleshooting)

## Camera setup

You only need to do this once per connection type. Menu names match Sony's [ZV-E10 Help Guide](https://helpguide.sony.net/ilc/2070/v1/en/index.html). The same steps are also inside the app under **How to set up the camera**.

### USB-C

1. `MENU` → Network → Smartphone Connect → Smartphone Connection: **Off**
2. `MENU` → Network → PC Remote Function → PC Remote: **On**
3. Same menu, PC Remote Cnct Method: **USB**
4. Still Img. Save Dest.: **PC+Camera** (keeps photos on both the SD card and the phone)
5. `MENU` → Setup → USB Power Supply: **Off** (stops the camera from draining your phone battery)
6. Connect camera and phone with a USB-C data cable, then open Lensmote

Android will ask for USB permission the first time you plug it in.

Charge-only cables won't work. If nothing happens when you plug it in, try the cable that came with the camera.

### Wi-Fi Direct

1. `MENU` → Network → Smartphone Connect → Smartphone Connection: **Off**
2. `MENU` → Network → PC Remote Function → PC Remote: **On**
3. Same menu, PC Remote Cnct Method: **Wi-Fi Direct**
4. Open **Wi-Fi Direct Info.** on the camera and join that network from your phone's Wi-Fi settings
5. In Lensmote, pick **Wi-Fi** and tap **Connect**

Your phone will probably warn you that the network has no internet and try to disconnect. Tell it to stay connected.

If your camera has a **Wi-Fi Frequency Band** option, 5 GHz is usually faster.

If both camera and phone are already on the same router or hotspot, you can type the camera's IP address under **How to set up the camera**.

### Bluetooth

1. `MENU` → Network → Bluetooth Settings → Bluetooth Function: **On**
2. `MENU` → Network → Bluetooth Rmt Ctrl: **On**
3. Bluetooth Settings → **Pairing**, then select the camera in Lensmote
4. Confirm on both devices

Bluetooth gives you buttons for shutter, REC, autofocus, C1, zoom, and manual focus. There's no live view or settings over Bluetooth because Sony's Bluetooth protocol only handles button presses.

## Using the monitor

![Home, monitor, and settings screens](screens.png)

### Gestures

| Input | What it does |
|---|---|
| Tap on image | Focus on that spot |
| Drag up / down | Exposure brighter or darker |
| Pinch, or **W** / **T** | Zoom (needs a power zoom lens or Clear Image Zoom enabled) |
| Rotate button | Switch portrait/landscape even if system rotation is locked |

The orientation you pick stays put until you disconnect.

### Buttons and controls

- **Big button:** REC in movie modes, photo in stills modes. The small button next to it does the other one. Volume keys press the big button.
- **Bottom settings bar:** tap a value to change it with the dial or list. Gray values are locked by the camera's current mode.
- **Sliders icon:** opens **All settings**, grouped by category.
- **Corners icon:** hides the UI so only the image is visible.
- **X:** disconnect.

A red frame around the screen means the camera is recording.

### Monitoring tools

These are drawn on your phone only. They never end up in your photos or videos.

| Tool | What it does |
|---|---|
| Peaking | Red edges on whatever is in focus |
| Zebra | Stripes on bright areas (60%, 70%, 80%, 95%, or 100%) |
| False color | Exposure color map (scale below) |
| Histogram | Live RGB histogram |
| Grid | Rule of thirds or center mark |
| Frame | Aspect ratio guides: 16:9, 9:16, 1:1, 4:5, 2.39:1 |
| Mirror | Flips the preview horizontally for filming yourself |
| S-Log3 → 709 | Applies a Rec.709 preview transform to flat S-Log3 footage |

False color bands (everything else stays gray):

| Color | Brightness | Meaning |
|---|---|---|
| Purple | under 3% | Crushed black, no detail |
| Blue | 3-10% | Very dark shadows |
| Green | 38-45% | Middle gray |
| Pink | 52-60% | Light skin |
| Yellow | 90-97% | Almost clipped |
| Red | over 97% | Clipped white, no detail |

### Keyboard shortcuts (Mac and tablets)

| Key | Action |
|---|---|
| `Space` | REC in movie modes, photo otherwise |
| `R` | Start / stop recording |
| `F` (hold) | Autofocus |
| `1`-`8`, then `←` / `→` | Pick a setting and change it |
| `P` / `Z` | Toggle peaking / zebra |
| `V` | Toggle image-only view |
| `G` | Open gallery |

## Photos and gallery

If **Still Img. Save Dest.** on the camera includes PC (like **PC+Camera**), photos show up in the thumbnail next to the shutter button, in the **Gallery** tab, and in your device's gallery:

| Platform | Location |
|---|---|
| Android | `Pictures/Lensmote` |
| macOS | `Pictures/Lensmote` |
| iOS / iPadOS | Photos app |

Only photos taken while Lensmote is connected appear here. Videos stay on the SD card, since Sony doesn't allow downloading videos over PC Remote.

## Live view speed

The top bar shows fps and latency in ms. Tap it to see what's slowing things down: the camera, the connection, settings reads, or your device.

**Why it sometimes drops to ~12 fps:** the camera controls its own frame rate. On the ZV-E10 it runs at 25 fps in decent light, and drops to around 12 fps in dark rooms in Auto or P mode. More light, a Movie mode, or S/M with a faster shutter brings it back up.

**Speed test:** in that same top-bar panel, this runs a ~20 second check comparing light vs. high-quality live view and keeps whichever is faster.

**Fast Wi-Fi:** on by default over Wi-Fi. It asks the camera for lighter live-view frames and, when photos are also saved to the SD card (**PC+Camera**), sends 2 MP copies to the phone while originals stay on the card. If the phone is the only save destination, it always sends the full original. Lensmote puts your camera settings back when you disconnect (or next time you connect if Wi-Fi drops).

## Troubleshooting

**"The camera is connected but PC Remote is off"**
Turn PC Remote on in the camera's Network menu and set the connection method to USB.

**Nothing happens when plugging in USB**
Most likely a charge-only USB-C cable. Try the original Sony cable or another cable that carries data.

**Camera doesn't answer over USB**
Turn the camera off and on, replug the cable, and try again. If it still fails, open **Technical details** on the home screen, copy the output, and [open an issue](../CONTRIBUTING.md).

**No camera found over Wi-Fi**
Check your phone's Wi-Fi settings. Phones love quietly switching away from networks with no internet.

**"The camera refused this phone"**
Pair again from the camera menu. On Bluetooth, remove the camera from your phone's Bluetooth settings first, then re-pair.

**A setting is grayed out**
The camera decides what's editable in each shooting mode. For example, ISO is locked in Auto, and on most bodies the mode dial only changes on the camera itself.

**A setting shows a number instead of a name**
Lensmote doesn't have a label for that value yet. Send a [camera report](../CONTRIBUTING.md#report-your-camera) so it can be added.
