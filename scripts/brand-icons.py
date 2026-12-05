#!/usr/bin/env python3
"""Draws the app icon and the brand marks for every platform, from code.

    python3 scripts/brand-icons.py

One design, drawn once: a white card, tilted, with the dotted letter of the
app's own green on it, on a green ground. Writes the iOS and watchOS icon
sets, the in-app marks (AppMark, LogoMark, LaunchLogo, the complication's
template glyph), the Android launcher mipmaps (legacy, round and adaptive
foreground), the Android and Wear in-app marks and the Wear tile preview.
Nothing here is a trademark of anybody: no ring, no "M", no provider blue.
Re-run after changing the colours or the letter.
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent

# The app's own green - the same as the first tile colour in LocalCards.
GREEN = (0x1B, 0x7F, 0x5B)
GREEN_TOP = (0x25, 0x9A, 0x6F)
GREEN_BOTTOM = (0x11, 0x62, 0x45)
DARK_TOP = (0x16, 0x26, 0x20)
DARK_BOTTOM = (0x0A, 0x14, 0x10)
WHITE = (255, 255, 255)

# The letter, as a dot matrix: an F on a 5 x 7 grid.
LETTER = [
    "XXXXX",
    "X....",
    "X....",
    "XXXX.",
    "X....",
    "X....",
    "X....",
]

SUPER = 4  # supersampling factor for smooth edges


def gradient(size, top, bottom):
    image = Image.new("RGBA", (size, size))
    pixels = image.load()
    for y in range(size):
        t = y / max(size - 1, 1)
        colour = tuple(round(top[i] + (bottom[i] - top[i]) * t) for i in range(3)) + (255,)
        for x in range(size):
            pixels[x, y] = colour
    return image


def card_mark(size, scale=1.0, dots=GREEN, card=WHITE, cut_dots=False, shadow=True):
    """The tilted card with the letter, on a transparent square of `size`.

    `scale` is the card's width as a fraction of the square. With `cut_dots`
    the letter is cut out of the card instead of drawn on it - for a template
    image, which is rendered by its alpha alone.
    """
    s = size * SUPER
    canvas = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    card_w = int(s * scale)
    card_h = int(card_w / 1.586)
    radius = int(card_w * 0.09)
    layer = Image.new("RGBA", (card_w, card_h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    draw.rounded_rectangle((0, 0, card_w - 1, card_h - 1), radius=radius, fill=card + (255,))

    # The letter: dots with gaps, sized to the card's height.
    rows, cols = len(LETTER), len(LETTER[0])
    cell = int(card_h * 0.72 / rows)
    dot = int(cell * 0.78)
    dot_radius = int(dot * 0.28)
    grid_w, grid_h = cols * cell, rows * cell
    ox = (card_w - grid_w) // 2 + (cell - dot) // 2
    oy = (card_h - grid_h) // 2 + (cell - dot) // 2
    for r, row in enumerate(LETTER):
        for c, ch in enumerate(row):
            if ch != "X":
                continue
            x0, y0 = ox + c * cell, oy + r * cell
            box = (x0, y0, x0 + dot, y0 + dot)
            if cut_dots:
                draw.rounded_rectangle(box, radius=dot_radius, fill=(0, 0, 0, 0))
            else:
                draw.rounded_rectangle(box, radius=dot_radius, fill=dots + (255,))

    layer = layer.rotate(8, resample=Image.BICUBIC, expand=True)
    x = (s - layer.width) // 2
    y = (s - layer.height) // 2
    if shadow:
        shade = Image.new("RGBA", (s, s), (0, 0, 0, 0))
        alpha = layer.split()[3].point(lambda a: int(a * 0.35))
        shade.paste((0, 0, 0, 255), (x, y + int(s * 0.03)), alpha)
        shade = shade.filter(ImageFilter.GaussianBlur(s * 0.03))
        canvas = Image.alpha_composite(canvas, shade)
    canvas.paste(layer, (x, y), layer)
    return canvas.resize((size, size), Image.LANCZOS)


def icon(size, dark=False):
    """The full-bleed icon: the mark on a green (or near-black) ground."""
    ground = gradient(size, DARK_TOP if dark else GREEN_TOP, DARK_BOTTOM if dark else GREEN_BOTTOM)
    return Image.alpha_composite(ground, card_mark(size, scale=0.66))


def rounded(image, radius_fraction):
    mask = Image.new("L", (image.width * SUPER, image.height * SUPER), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, mask.width - 1, mask.height - 1), radius=int(mask.width * radius_fraction), fill=255
    )
    out = image.copy()
    out.putalpha(mask.resize(image.size, Image.LANCZOS))
    return out


def circular(image):
    mask = Image.new("L", (image.width * SUPER, image.height * SUPER), 0)
    ImageDraw.Draw(mask).ellipse((0, 0, mask.width - 1, mask.height - 1), fill=255)
    out = image.copy()
    out.putalpha(mask.resize(image.size, Image.LANCZOS))
    return out


def save(image, path, rgb=False):
    path = ROOT / path
    path.parent.mkdir(parents=True, exist_ok=True)
    (image.convert("RGB") if rgb else image).save(path, optimize=True)
    print(path.relative_to(ROOT), image.size)


def main():
    # iOS and watchOS icons. Apple masks the corners itself.
    save(icon(1024), "iosApp/OpenMultisport/Assets.xcassets/AppIcon.appiconset/icon-1024.png", rgb=True)
    save(icon(1024, dark=True), "iosApp/OpenMultisport/Assets.xcassets/AppIcon.appiconset/icon-1024-dark.png", rgb=True)
    save(icon(1024), "iosApp/OpenMultisportWatch/Assets.xcassets/AppIcon.appiconset/icon-1024.png", rgb=True)

    # In-app marks. AppMark is the icon small, clipped by the views; LogoMark
    # and LaunchLogo are the card alone on nothing.
    save(icon(240), "iosApp/OpenMultisport/Assets.xcassets/AppMark.imageset/appmark.png", rgb=True)
    for scale, suffix in ((1, ""), (2, "@2x"), (3, "@3x")):
        save(card_mark(80 * scale, scale=0.92), f"iosApp/OpenMultisport/Assets.xcassets/LogoMark.imageset/logo{suffix}.png")
        save(card_mark(200 * scale, scale=0.92), f"iosApp/OpenMultisport/Assets.xcassets/LaunchLogo.imageset/logo{suffix}.png")
        # A template: alpha only, so the letter is cut out of the card.
        save(
            card_mark(58 * scale, scale=0.96, cut_dots=True, shadow=False),
            f"iosApp/OpenMultisportWatchWidget/Assets.xcassets/ComplicationIcon.imageset/logo{suffix}.png",
        )

    # Android. The adaptive foreground is a 108dp canvas whose middle 66dp is
    # the safe zone, so the mark takes 58% of it; the legacy icons carry their
    # own rounded ground.
    densities = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
    for module in ("androidApp", "wearApp"):
        for density, factor in densities.items():
            legacy = int(48 * factor)
            foreground = int(108 * factor)
            base = f"{module}/src/main/res/mipmap-{density}"
            save(rounded(icon(legacy), 0.2), f"{base}/ic_launcher.png")
            save(circular(icon(legacy)), f"{base}/ic_launcher_round.png")
            save(card_mark(foreground, scale=0.58), f"{base}/ic_launcher_foreground.png")

    save(icon(240), "androidApp/src/main/res/drawable-nodpi/app_mark.png", rgb=True)
    save(card_mark(240, scale=0.92), "androidApp/src/main/res/drawable-nodpi/logo_mark.png")
    save(card_mark(174, scale=0.92), "wearApp/src/main/res/drawable-nodpi/logo_mark.png")
    save(icon(512), "wearApp/src/main/res/drawable/tile_preview.png", rgb=True)
    save(icon(512), "wearApp/src/main/res/drawable-round/tile_preview.png", rgb=True)


if __name__ == "__main__":
    main()
