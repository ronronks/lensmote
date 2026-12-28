"""Draws the app icon at every size the platforms ask for. Needs Pillow.

Run from the project folder: python3 tool/make_icons.py
"""

from pathlib import Path

from PIL import Image, ImageDraw

GROUND, FRAME, LAMP = "#1B1B1B", "#EDEDED", "#F03A30"
MASTER = 2048


def draw(rounded: bool, scale: float = 1.0) -> Image.Image:
    """A viewfinder with the tally lamp lit. Apple rounds phone icons itself, but not Mac ones."""
    icon = Image.new("RGBA", (MASTER, MASTER), (0, 0, 0, 0))
    pen = ImageDraw.Draw(icon)
    if rounded:
        pen.rounded_rectangle((200, 200, 1848, 1848), radius=370, fill=GROUND)
        scale *= 0.8
    else:
        pen.rectangle((0, 0, MASTER, MASTER), fill=GROUND)
    middle = MASTER / 2
    half, arm, width = 620 * scale, 300 * scale, 92 * scale
    for sx in (-1, 1):
        for sy in (-1, 1):
            x, y = middle + sx * half, middle + sy * half
            for end in ((x - sx * arm, y), (x, y - sy * arm)):
                left, right = sorted((x, end[0]))
                top, bottom = sorted((y, end[1]))
                box = (left - width / 2, top - width / 2, right + width / 2, bottom + width / 2)
                pen.rounded_rectangle(box, radius=width / 2, fill=FRAME)
    lamp = 300 * scale
    pen.ellipse((middle - lamp, middle - lamp, middle + lamp, middle + lamp), fill=LAMP)
    return icon


def replace(folder: str, pattern: str, master: Image.Image, opaque: bool = False) -> None:
    for path in sorted(Path(folder).glob(pattern)):
        size = Image.open(path).size
        icon = master.resize(size, Image.LANCZOS)
        (icon.convert("RGB") if opaque else icon).save(path)


square, small, mac = draw(False), draw(False, 0.8), draw(True)
replace("ios/Runner/Assets.xcassets/AppIcon.appiconset", "*.png", square, opaque=True)
replace("macos/Runner/Assets.xcassets/AppIcon.appiconset", "*.png", mac)
replace("android/app/src/main/res", "mipmap-*/ic_launcher.png", square)
replace("web/icons", "Icon-[0-9]*.png", square)
replace("web/icons", "Icon-maskable-*.png", small)
replace("web", "favicon.png", square)
