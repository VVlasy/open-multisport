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

Both covers add a Garmin beside the other watch, its screen the Wear OS
capture (the Garmin page is drawn to the same design), and the Connect IQ
Store's hero (1800x1000) and 1024 icon go under build/store/garmin/.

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
NAME = "Open Multisport"
LANGS = ["en", "cs", "sk", "bg", "hr", "tr"]

# The line under the name. Not the store subtitle, which has 30 characters
# and lives in fastlane/metadata; this one has the whole page.
TAGLINE = {
    "en": "Your card on Apple Watch and Garmin",
    "cs": "Vaše karta na Apple Watch a Garminu",
    "sk": "Vaša karta na Apple Watch a Garmine",
    "bg": "Картата ви на Apple Watch и Garmin",
    "hr": "Vaša kartica na Apple Watchu i Garminu",
    "tr": "Kartın Apple Watch ve Garmin'de",
}
# Google Play shows the Android pair, never the Apple one.
TAGLINE_PLAY = {
    "en": "Your card on Wear OS and Garmin",
    "cs": "Vaše karta na Wear OS a Garminu",
    "sk": "Vaša karta na Wear OS a Garmine",
    "bg": "Картата ви на Wear OS и Garmin",
    "hr": "Vaša kartica na Wear OS-u i Garminu",
    "tr": "Kartın Wear OS ve Garmin'de",
}
# The Connect IQ Store's hero: the Garmin and the phone that hands it the card.
TAGLINE_GARMIN = {
    "en": "Your card on your Garmin, from your phone",
    "cs": "Vaše karta na Garminu, z telefonu",
    "sk": "Vaša karta na Garmine, z telefónu",
    "bg": "Картата ви на Garmin, от телефона",
    "hr": "Vaša kartica na Garminu, s telefona",
    "tr": "Kartın Garmin'de, telefonundan",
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


BADGE = Path.home() / "Library/Application Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-9.2.0-2026-06-09-92a1605b2/resources/ux-guide/connect_iq_logo.png"


def garmin(shot, width, badge=True):
    """A Garmin: a round case with a thick bezel ringed with ticks and its
    five buttons on the case edge where a fenix has them - two and four
    o'clock on the right, eight, nine and ten on the left, each radial -
    around a round screen, and under the face the Connect IQ badge Garmin
    licenses for exactly this. The screen is the Wear OS capture: the
    Garmin page is drawn to the same design, so it is the same picture.
    Returns the body, the face's radius, and the face's box within the
    body, for the shadow."""
    import math
    bezel = round(width * 0.11)
    screen_d = width - 2 * bezel
    btn_len = round(width * 0.075)
    btn_wid = round(width * 0.13)
    pad = btn_len + 2
    badge_img = Image.open(BADGE).convert("RGBA") if badge else None
    badge_w = round(width * 0.60)
    badge_h = round(badge_img.height * badge_w / badge_img.width) if badge_img else 0
    gap = round(width * 0.09) if badge_img else 0
    body = Image.new("RGBA", (width + 2 * pad, width + 2 * pad + gap + badge_h), (0, 0, 0, 0))
    cx, cy = pad + width / 2, pad + width / 2
    # the buttons first, radial, their inner ends under the case
    for deg in (-30, 30, 150, 180, 210):
        reach = btn_len + round(width * 0.08)
        btn = Image.new("RGBA", (reach, btn_wid), (0, 0, 0, 0))
        ImageDraw.Draw(btn).rounded_rectangle((0, 0, reach - 1, btn_wid - 1), radius=btn_wid // 2, fill=EDGE)
        rotated = btn.rotate(-deg, expand=True, resample=Image.BICUBIC)
        r = width / 2 - round(width * 0.08) + reach / 2
        px, py = cx + r * math.cos(math.radians(deg)), cy + r * math.sin(math.radians(deg))
        body.alpha_composite(rotated, (round(px - rotated.width / 2), round(py - rotated.height / 2)))
    draw = ImageDraw.Draw(body)
    draw.ellipse((pad, pad, pad + width - 1, pad + width - 1), fill=BEZEL, outline=EDGE, width=2)
    # the bezel's ring of ticks, the fenix family's mark
    r_out, r_in = width / 2 - round(width * 0.03), width / 2 - round(width * 0.075)
    for i in range(60):
        a = math.radians(i * 6)
        long = i % 5 == 0
        r1 = r_in - (round(width * 0.012) if long else 0)
        draw.line((cx + r1 * math.cos(a), cy + r1 * math.sin(a), cx + r_out * math.cos(a), cy + r_out * math.sin(a)),
                  fill=(92, 92, 98) if long else (64, 64, 70), width=max(1, round(width * (0.008 if long else 0.005))))
    screen = shot.convert("RGBA").resize((screen_d, screen_d), Image.LANCZOS)
    mask = Image.new("L", (screen_d, screen_d), 0)
    ImageDraw.Draw(mask).ellipse((0, 0, screen_d - 1, screen_d - 1), fill=255)
    body.paste(screen, (pad + bezel, pad + bezel), mask)
    if badge_img:
        badge_img = badge_img.resize((badge_w, badge_h), Image.LANCZOS)
        body.alpha_composite(badge_img, (round(cx - badge_w / 2), pad + width + gap))
    return body, width // 2, (pad, pad, pad + width, pad + width)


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


def cover(lang, phone_shot, watch_shot, size=(1320, 2868), garmin_shot=None, tagline=None):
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
                round(190 * k), round(132 * k), round(56 * k), (tagline or TAGLINE).get(lang, ""))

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

    # The Garmin beside the Apple Watch, a little behind and lower-left,
    # its screen the Wear capture: the two watches the card can live on.
    if garmin_shot is not None:
        garmin_w = round(400 * k)
        gbody, gradius, gface = garmin(garmin_shot, garmin_w)
        gx, gy = wx - gbody.width + round(40 * k), H - margin - gbody.height + round(10 * k)
        shadow(canvas, (gx + gface[0], gy + gface[1], gx + gface[2], gy + gface[3]), gradius, blur=round(30 * k), offset=(0, round(20 * k)), alpha=80)
        canvas.alpha_composite(gbody, (gx, gy))
    return canvas.convert("RGB")


def landscape(lang, phone_shot, watch_shot, size, android=False, garmin_shot=None, tagline=None):
    """The page on its side: name and tagline in the upper-left quadrant, the
    phone standing in the lower-right one and running off the bottom edge so
    its code is what shows, the watch in front of its lower-left corner.
    Everything scales with the height, so the App Store landscape tier and
    the Play feature graphic are the same drawing."""
    W, H = size
    k = H / 1320
    canvas = Image.new("RGBA", (W, H), WHITE + (255,))
    margin = round(96 * k)
    title_block(canvas, (margin, margin), W // 2 - margin, round(200 * k), round(150 * k), round(64 * k), (tagline or TAGLINE).get(lang, ""))

    phone_w = round(640 * k)
    body, radius = phone(phone_shot, phone_w, android=android)
    px, py = W - margin - phone_w - round(80 * k), round(180 * k)
    shadow(canvas, (px, py, px + phone_w, py + body.height), radius, blur=round(40 * k), offset=(0, round(28 * k)), alpha=60)
    canvas.alpha_composite(body, (px, py))

    wx = px
    if watch_shot is not None:
        watch_w = round(420 * k)
        wbody, wradius = watch(watch_shot, watch_w, round_face=android)
        wx, wy = px - watch_w // 2 - round(60 * k), H - wbody.height + round(70 * k)
        shadow(canvas, (wx, wy, wx + watch_w, wy + wbody.height), wradius, blur=round(30 * k), offset=(0, round(20 * k)), alpha=80)
        canvas.alpha_composite(wbody, (wx, wy))

    # The Garmin to the left of the other watch, a little higher: the two
    # watches the card can live on, side by side.
    if garmin_shot is not None:
        garmin_w = round(430 * k)
        gbody, gradius, gface = garmin(garmin_shot, garmin_w)
        gx, gy = wx - gbody.width - round(10 * k), H - gbody.height - round(30 * k)
        shadow(canvas, (gx + gface[0], gy + gface[1], gx + gface[2], gy + gface[3]), gradius, blur=round(30 * k), offset=(0, round(20 * k)), alpha=80)
        canvas.alpha_composite(gbody, (gx, gy))
    return canvas.convert("RGB")


def feature(lang, phone_shot, watch_shot):
    """1024x500, the Google Play feature graphic, with the Android phone, the
    Wear OS watch and, from the same capture, the Garmin."""
    return landscape(lang, phone_shot, watch_shot, (1024, 500), android=True, garmin_shot=watch_shot, tagline=TAGLINE_PLAY)


def hero(lang, phone_shot, garmin_shot):
    """1800x1000, the Connect IQ Store's hero image: the name and the line,
    the Garmin large in front, the phone behind it to the right."""
    W, H = 1800, 1000
    k = H / 1320
    canvas = Image.new("RGBA", (W, H), WHITE + (255,))
    margin = round(96 * k)
    title_block(canvas, (margin, margin), W // 2 - margin, round(200 * k), round(150 * k), round(64 * k), TAGLINE_GARMIN.get(lang, ""))
    phone_w = round(520 * k)
    body, radius = phone(phone_shot, phone_w)
    px, py = W - margin // 2 - phone_w, round(140 * k)
    shadow(canvas, (px, py, px + phone_w, py + body.height), radius, blur=round(40 * k), offset=(0, round(28 * k)), alpha=60)
    canvas.alpha_composite(body, (px, py))
    # The Garmin in front, lower-left of the phone, clear of the tagline:
    # its left edge never comes past the middle of the page.
    garmin_w = round(600 * k)
    gbody, gradius, gface = garmin(garmin_shot, garmin_w)
    gx = max(px - gbody.width + round(160 * k), round(W * 0.50))
    gy = H - gbody.height - round(20 * k)
    shadow(canvas, (gx + gface[0], gy + gface[1], gx + gface[2], gy + gface[3]), gradius, blur=round(40 * k), offset=(0, round(24 * k)), alpha=80)
    canvas.alpha_composite(gbody, (gx, gy))
    return canvas.convert("RGB")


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
    # The Connect IQ Store's icon: 1024 square, no transparency, no rounding.
    (STORE / "garmin").mkdir(parents=True, exist_ok=True)
    out = STORE / "garmin" / "icon-1024.png"
    Image.open(ICON).convert("RGB").resize((1024, 1024), Image.LANCZOS).save(out, optimize=True)
    print(out.relative_to(ROOT))
    for lang in langs:
        # The Garmin's screen comes from the Wear capture, which is the same
        # design; without one the cover shows the Apple Watch alone.
        wear_path = STORE / "wear" / lang / "card.png"
        garmin_shot = Image.open(wear_path) if wear_path.exists() else None
        if apple := captures("phone", "watch", lang):
            for tier, (portrait, wide) in TIERS.items():
                folder = STORE / "cover" / tier
                folder.mkdir(parents=True, exist_ok=True)
                out = folder / f"{lang}.png"
                cover(lang, *apple, portrait, garmin_shot=garmin_shot).save(out, optimize=True)
                print(out.relative_to(ROOT))
                out = folder / f"{lang}-landscape.png"
                landscape(lang, *apple, wide, garmin_shot=garmin_shot).save(out, optimize=True)
                print(out.relative_to(ROOT))
            if garmin_shot is not None:
                (STORE / "garmin").mkdir(parents=True, exist_ok=True)
                out = STORE / "garmin" / f"hero-{lang}.png"
                hero(lang, apple[0], garmin_shot).save(out, optimize=True)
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
