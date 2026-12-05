#!/usr/bin/env python3
"""Draws the App Store cover and the Google Play graphics from the captured
screenshots - a white page with the name top-left and the phone and the
watch, framed, bottom-right.

    python3 scripts/store-cover.py            # every language with captures
    python3 scripts/store-cover.py en cs      # just these

App Store: reads build/store/phone/<lang>/card.png and
build/store/watch/<lang>/card.png, as the recipe in docs/STORE-LISTING.md
leaves them, and writes build/store/cover/<lang>.png (1320x2868, the 6.9"
iPhone tier, portrait) and build/store/cover/<lang>-landscape.png (2868x1320,
the same tier on its side), plus the same two under build/store/cover/6.5/
at 1284x2778 and 2778x1284 - App Store Connect's 6.5" slot takes only those,
and refuses the 6.9" pixels with a list of the sizes it wants.

Google Play: reads build/store/android/<lang>/card.png and, when there is
one, build/store/wear/<lang>/card.png - captures of the Android and Wear OS
apps, never the Apple ones; a Play listing that shows an iPhone is a policy
problem and a bad joke - and writes build/store/play/feature-<lang>.png
(1024x500) and build/store/play/icon-512.png. Without a Wear capture the
feature graphic shows the phone alone; languages without an Android capture
are skipped, not faked.

The name is the app's, the line under it is the cover tagline below, one
line, never wrapped. Frames are drawn here - no third-party device art,
nothing to license.
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
STORE = ROOT / "build" / "store"
ICON = ROOT / "iosApp/OpenMultisport/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
# The name, from brand.properties - see that file.
NAME = next(
    line.split("=", 1)[1].strip()
    for line in (ROOT / "brand.properties").read_text().splitlines()
    if line.startswith("brand.displayName=")
)
LANGS = ["en", "cs", "sk", "bg", "hr", "tr"]

# The line under the name. Not the store subtitle, which has 30 characters
# and lives in fastlane/metadata; this one has the whole page.
TAGLINE = {
    "en": "Check-in code everywhere you wanted it",
    "cs": "Kód pro vstup všude, kde jste ho chtěli mít",
    "sk": "Kód na vstup všade, kde ste ho chceli mať",
    "bg": "Кодът за вход навсякъде, където сте го искали",
    "hr": "Kod za ulaz svugdje gdje ste ga htjeli",
    "tr": "Giriş kodun, istediğin her yerde",
}

INK = (17, 17, 19)
MUTED = (110, 112, 120)
WHITE = (255, 255, 255)
BEZEL = (12, 12, 14)
EDGE = (58, 58, 62)


def font(size, weight="Bold"):
    """San Francisco, as the app itself is set in. SFNS.ttf is a variable
    font, so the weight is a named instance; Helvetica Neue if the Pillow
    build cannot vary fonts."""
    try:
        f = ImageFont.truetype("/System/Library/Fonts/SFNS.ttf", size)
        f.set_variation_by_name(weight)
        return f
    except Exception:
        index = {"Bold": 1, "Regular": 0}.get(weight, 0)
        return ImageFont.truetype("/System/Library/Fonts/HelveticaNeue.ttc", size, index=index)


def rounded_mask(size, radius):
    mask = Image.new("L", size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), radius=radius, fill=255)
    return mask


def shadow(canvas, box, radius, blur=40, offset=(0, 28), alpha=70):
    """A soft drop shadow under a rounded box, so the devices sit on the page
    rather than float in it."""
    x0, y0, x1, y1 = box
    pad = blur * 3
    layer = Image.new("RGBA", (x1 - x0 + 2 * pad, y1 - y0 + 2 * pad), (0, 0, 0, 0))
    ImageDraw.Draw(layer).rounded_rectangle(
        (pad, pad, pad + x1 - x0, pad + y1 - y0), radius=radius, fill=(0, 0, 0, alpha)
    )
    layer = layer.filter(ImageFilter.GaussianBlur(blur))
    canvas.alpha_composite(layer, (x0 - pad + offset[0], y0 - pad + offset[1]))


def phone(shot, width, android=False):
    """A phone: a dark bezel around the screenshot, its corners rounded to
    match, and the camera the capture does not include - the Dynamic Island
    on the iPhone, a punch hole on the Android one."""
    bezel = round(width * 0.035)
    screen_w = width - 2 * bezel
    screen_h = round(shot.height * screen_w / shot.width)
    height = screen_h + 2 * bezel
    outer_r = round(width * 0.155)
    inner_r = outer_r - bezel

    body = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    draw = ImageDraw.Draw(body)
    draw.rounded_rectangle((0, 0, width - 1, height - 1), radius=outer_r, fill=BEZEL, outline=EDGE, width=2)

    screen = shot.convert("RGBA").resize((screen_w, screen_h), Image.LANCZOS)
    body.paste(screen, (bezel, bezel), rounded_mask(screen.size, inner_r))

    if android:
        hole = round(screen_w * 0.05)
        hx, hy = bezel + (screen_w - hole) // 2, bezel + round(screen_w * 0.02)
        draw.ellipse((hx, hy, hx + hole, hy + hole), fill=BEZEL)
    else:
        island_w, island_h = round(screen_w * 0.26), round(screen_w * 0.076)
        ix = bezel + (screen_w - island_w) // 2
        iy = bezel + round(screen_w * 0.026)
        draw.rounded_rectangle((ix, iy, ix + island_w, iy + island_h), radius=island_h // 2, fill=BEZEL)
    return body, outer_r


def watch(shot, width, round_face=False):
    """A watch: a case, the screen inset in it, the crown and a button on the
    right. No band - it sits in front of the phone, and straps would only
    clutter the corner. Round for a Wear OS capture, which is a circle."""
    bezel = round(width * 0.075)
    screen_w = width - 2 * bezel
    screen_h = round(shot.height * screen_w / shot.width)
    height = screen_h + 2 * bezel
    case_r = (width // 2) if round_face else round(width * 0.24)
    screen_r = (screen_w // 2) if round_face else round(screen_w * 0.20)
    crown_w = round(width * 0.06)

    body = Image.new("RGBA", (width + crown_w, height), (0, 0, 0, 0))
    draw = ImageDraw.Draw(body)
    # crown and side button, tucked behind the case edge
    cy = round(height * 0.30)
    draw.rounded_rectangle((width - 6, cy, width + crown_w, cy + round(height * 0.14)), radius=crown_w // 2, fill=EDGE)
    by = round(height * 0.52)
    draw.rounded_rectangle((width - 6, by, width + crown_w - 4, by + round(height * 0.18)), radius=crown_w // 3, fill=EDGE)
    draw.rounded_rectangle((0, 0, width - 1, height - 1), radius=case_r, fill=BEZEL, outline=EDGE, width=2)

    screen = shot.convert("RGBA").resize((screen_w, screen_h), Image.LANCZOS)
    body.paste(screen, (bezel, bezel), rounded_mask(screen.size, screen_r))
    return body, case_r


def app_icon(size):
    icon = Image.open(ICON).convert("RGBA").resize((size, size), Image.LANCZOS)
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.paste(icon, (0, 0), rounded_mask((size, size), round(size * 0.225)))
    return out


def fitted(draw, text, size, max_width, weight="Regular"):
    """The largest font at or under `size` that keeps `text` on one line
    within `max_width` - the tagline is never broken across lines."""
    while size > 8:
        fnt = font(size, weight)
        if draw.textlength(text, font=fnt) <= max_width:
            return fnt
        size -= 2
    return font(size, weight)


def title_block(canvas, origin, max_width, icon_size, name_size, tag_size, tagline):
    """Icon, the name on two lines, the tagline on one. Returns the bottom."""
    draw = ImageDraw.Draw(canvas)
    x, y = origin
    canvas.alpha_composite(app_icon(icon_size), (x, y))
    y += icon_size + round(name_size * 0.55)
    name_font = font(name_size, "Bold")
    for word in NAME.split():
        draw.text((x - round(name_size * 0.06), y), word, font=name_font, fill=INK)
        y += round(name_size * 1.08)
    if tagline:
        y += round(tag_size * 0.55)
        draw.text((x, y), tagline, font=fitted(draw, tagline, tag_size, max_width), fill=MUTED)
        y += round(tag_size * 1.3)
    return y


def cover(lang, phone_shot, watch_shot, size=(1320, 2868)):
    """Portrait. Name top-left, devices bottom-right, and the diagonal between
    them left white on purpose - it is what makes the page read as a cover
    rather than another screenshot. Laid out for 1320x2868 and scaled by the
    width for the other portrait tiers, whose proportions are the same."""
    W, H = size
    k = W / 1320
    canvas = Image.new("RGBA", (W, H), WHITE + (255,))
    margin = round(96 * k)
    # The tagline stays one line and may run past the quadrant's edge; the
    # block is still anchored top-left and the lower half is still empty.
    title_block(canvas, (margin, margin + round(40 * k)), W - 2 * margin,
                round(190 * k), round(132 * k), round(56 * k), TAGLINE.get(lang, ""))

    # The phone fills the lower-right quadrant top to bottom and runs off the
    # page; the watch sits in front of its lower-left corner.
    phone_w = round(620 * k)
    body, radius = phone(phone_shot, phone_w)
    px, py = W - margin // 2 - phone_w, H // 2 + round(60 * k)
    shadow(canvas, (px, py, px + phone_w, py + body.height), radius, blur=round(40 * k), offset=(0, round(28 * k)))
    canvas.alpha_composite(body, (px, py))

    watch_w = round(380 * k)
    wbody, wradius = watch(watch_shot, watch_w)
    wx, wy = px - watch_w // 2 + round(40 * k), H - margin - wbody.height + round(20 * k)
    shadow(canvas, (wx, wy, wx + watch_w, wy + wbody.height), wradius, blur=round(30 * k), offset=(0, round(20 * k)), alpha=90)
    canvas.alpha_composite(wbody, (wx, wy))
    return canvas.convert("RGB")


def landscape(lang, phone_shot, watch_shot, size, android=False):
    """The page on its side: name and tagline in the upper-left quadrant, the
    phone standing in the lower-right one and running off the bottom edge so
    its code is what shows, the watch in front of its lower-left corner.
    Everything scales with the height, so the App Store landscape tier and
    the Play feature graphic are the same drawing."""
    W, H = size
    k = H / 1320
    canvas = Image.new("RGBA", (W, H), WHITE + (255,))
    margin = round(96 * k)
    title_block(canvas, (margin, margin), W // 2 - margin, round(200 * k), round(150 * k), round(64 * k), TAGLINE.get(lang, ""))

    phone_w = round(640 * k)
    body, radius = phone(phone_shot, phone_w, android=android)
    px, py = W - margin - phone_w - round(80 * k), round(180 * k)
    shadow(canvas, (px, py, px + phone_w, py + body.height), radius, blur=round(40 * k), offset=(0, round(28 * k)), alpha=60)
    canvas.alpha_composite(body, (px, py))

    if watch_shot is not None:
        watch_w = round(420 * k)
        wbody, wradius = watch(watch_shot, watch_w, round_face=android)
        wx, wy = px - watch_w // 2 - round(60 * k), H - wbody.height + round(70 * k)
        shadow(canvas, (wx, wy, wx + watch_w, wy + wbody.height), wradius, blur=round(30 * k), offset=(0, round(20 * k)), alpha=80)
        canvas.alpha_composite(wbody, (wx, wy))
    return canvas.convert("RGB")


def feature(lang, phone_shot, watch_shot):
    """1024x500, the Google Play feature graphic, with the Android phone and
    the Wear OS watch."""
    return landscape(lang, phone_shot, watch_shot, (1024, 500), android=True)


def play_icon():
    """512x512, square: Play masks it itself. The same artwork as the Android
    launcher icon, from the one file that has it at full size."""
    return Image.open(ICON).convert("RGBA").resize((512, 512), Image.LANCZOS)


def captures(phone_dir, watch_dir, lang, watch_optional=False):
    phone_path = STORE / phone_dir / lang / "card.png"
    watch_path = STORE / watch_dir / lang / "card.png"
    if not phone_path.exists():
        return None
    if watch_path.exists():
        return Image.open(phone_path), Image.open(watch_path)
    return (Image.open(phone_path), None) if watch_optional else None


# App Store Connect slots and the pixel sizes each one accepts, portrait
# then landscape. The 6.9" set is enough for every iPhone; the 6.5" one is
# here because the console offers that slot too and rejects 6.9" pixels in it.
TIERS = {"": ((1320, 2868), (2868, 1320)), "6.5": ((1284, 2778), (2778, 1284))}


def main(langs):
    (STORE / "cover").mkdir(parents=True, exist_ok=True)
    (STORE / "play").mkdir(parents=True, exist_ok=True)
    out = STORE / "play" / "icon-512.png"
    play_icon().save(out, optimize=True)
    print(out.relative_to(ROOT))
    for lang in langs:
        if apple := captures("phone", "watch", lang):
            for tier, (portrait, wide) in TIERS.items():
                folder = STORE / "cover" / tier
                folder.mkdir(parents=True, exist_ok=True)
                out = folder / f"{lang}.png"
                cover(lang, *apple, portrait).save(out, optimize=True)
                print(out.relative_to(ROOT))
                out = folder / f"{lang}-landscape.png"
                landscape(lang, *apple, wide).save(out, optimize=True)
                print(out.relative_to(ROOT))
        else:
            print(f"{lang}: no iPhone/Apple Watch captures under build/store/phone and watch, cover skipped")
        if android := captures("android", "wear", lang, watch_optional=True):
            out = STORE / "play" / f"feature-{lang}.png"
            feature(lang, *android).save(out, optimize=True)
            print(out.relative_to(ROOT), "" if android[1] is not None else "(phone only - no Wear OS capture yet)")
        else:
            print(f"{lang}: no Android capture under build/store/android, feature graphic skipped")


if __name__ == "__main__":
    main(sys.argv[1:] or LANGS)
