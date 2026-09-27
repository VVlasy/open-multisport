#!/usr/bin/env python3
"""Generates the Android apps' translated string tables from the iOS ones.

The iOS app carries six languages in iosApp/Localizations/<lang>.lproj, keyed
on the English source sentence. The Android apps keep their English source in
res/values/strings.xml under resource names, so this script matches each
Android sentence to its iOS key and writes res/values-<lang>/strings.xml with
the translation.

The two apps do not say quite the same words: where iOS says "iPhone" and
"Apple Watch", Android says "phone" and "watch". Matching tries those
substitutions on the English side, and the translated sentence gets the
brand words swapped by a small per-language table. That is a mechanical
substitution, not a translation - the iOS files are machine-translated and
flagged for native review already, and these inherit the flag.

A sentence with no match is left out, so Android falls back to English for
it. Run from the repository root; re-run after either side's strings change.
"""
import html
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
LANGUAGES = ["cs", "sk", "bg", "hr", "tr"]
MODULES = ["androidApp", "wearApp"]

# English rewrites, Android -> iOS, tried in order until a key matches.
ENGLISH_VARIANTS = [
    [],
    [("this phone", "this iPhone"), ("your phone", "your iPhone")],
    [("this phone", "this iPhone"), ("your phone", "your iPhone"), ("connects", "wakes")],
    [("this phone", "this iPhone"), ("your phone", "your iPhone"), ("connects", "wakes"), ("your watch", "your Apple Watch")],
    [("Wear OS watch", "Apple Watch"), ("this phone", "this iPhone")],
    [("Revoke from watch", "Revoke from Watch")],
    [("Watch", "Apple Watch")],
    [("this phone", "this iPhone"), ("your phone", "your iPhone"), ("your watch", "your Apple Watch"), ("to watch", "to Watch"), ("phone", "iPhone")],
    [("this phone", "this iPhone"), ("your phone", "your iPhone"), ("your watch", "your Apple Watch"), ("to watch", "to Apple Watch"), ("phone", "iPhone")],
    [("this phone", "this iPhone"), ("your phone", "your iPhone"), ("watch", "Apple Watch"), ("phone", "iPhone")],
    [("This phone", "This iPhone"), ("this phone", "this iPhone"), ("its watch", "its Apple Watch"), ("your watch", "your Apple Watch"), ("phone", "iPhone")],
    [("phone", "iPhone")],
    [("watch", "Apple Watch")],
    [("Phone", "iPhone")],
    [("Card is on this phone", "Card is on this iPhone")],
]

# Sentences that exist only on Android, or whose mechanically brand-swapped iOS
# translation is ungrammatical, translated here; these win over a match. Same
# standing as the iOS files: machine-grade, awaiting a native reader.
MANUAL = {
    "cs": {
        "custody_choose_connected": "Připojeno k tomuto telefonu",
        "custody_choose_detail": "Tento telefon je spárovaný s více než jedněmi hodinkami. Vyberte ty, na kterých má karta být.",
        "custody_choose_away": "Nepřipojeno — kartu převezme, až se příště připojí",
        "custody_choose_unidentified": "Nejprve na těchto hodinkách otevřete OpenMultisport",
        "signin_keystore_note": "Token je uložen v Android Keystore. Nikam jinam se nic neposílá.",
        "code_description": "Kód pro odbavení",
        "usage_visits": "%1$d návštěv",
        "watch_visits": "%1$d návštěv",
        "watch_left_this_period": "V tomto období zbývá %1$d",
        "watch_refresh": "Obnovit",
        "transfer_block_no_app_detail": "Nejprve nainstalujte aplikaci do hodinek: otevřete na hodinkách Obchod Play a nainstalujte OpenMultisport.",
        "setup_caption_code_required": "V dalším kroku bude potřeba ověřovací kód.",
        "setup_review_code_hint": "Zadejte ověřovací kód pro tento účet.",
        "watch_connected_now": "Hodinky právě připojeny",
        "watch_details_note": "„Hodinky právě připojeny“ platí jen tehdy, když jsou hodinky v dosahu Bluetooth nebo Wi-Fi tohoto telefonu. Pro odbavení ze zápěstí to není potřeba.",
    },
    "sk": {
        "custody_choose_connected": "Pripojené k tomuto telefónu",
        "custody_choose_detail": "Tento telefón je spárovaný s viacerými hodinkami. Vyberte tie, na ktorých má byť karta.",
        "custody_choose_away": "Nepripojené — kartu prevezme, keď sa nabudúce pripojí",
        "custody_choose_unidentified": "Najprv na týchto hodinkách otvorte OpenMultisport",
        "signin_keystore_note": "Token je uložený v Android Keystore. Nikam inam sa nič neposiela.",
        "code_description": "Kód na odbavenie",
        "usage_visits": "%1$d návštev",
        "watch_visits": "%1$d návštev",
        "watch_left_this_period": "V tomto období zostáva %1$d",
        "watch_refresh": "Obnoviť",
        "transfer_block_no_app_detail": "Najprv nainštalujte aplikáciu do hodiniek: otvorte na hodinkách Obchod Play a nainštalujte OpenMultisport.",
        "setup_caption_code_required": "V ďalšom kroku bude potrebný overovací kód.",
        "setup_review_code_hint": "Zadajte overovací kód pre tento účet.",
        "watch_connected_now": "Hodinky práve pripojené",
        "watch_details_note": "„Hodinky práve pripojené“ platí len vtedy, keď sú hodinky v dosahu Bluetooth alebo Wi-Fi tohto telefónu. Na odbavenie zo zápästia to nie je potrebné.",
    },
    "bg": {
        "custody_choose_title": "Кой часовник?",
        "custody_choose_detail": "Този телефон е сдвоен с повече от един часовник. Изберете този, на който да бъде картата.",
        "custody_choose_connected": "Свързан с този телефон",
        "custody_choose_away": "Не е свързан — ще поеме картата при следващото свързване",
        "custody_choose_unidentified": "Първо отворете OpenMultisport на този часовник",
        "signin_keystore_note": "Токенът се пази в Android Keystore. Нищо не се изпраща другаде.",
        "code_description": "Код за чекиране",
        "usage_visits": "%1$d посещения",
        "watch_visits": "%1$d посещения",
        "watch_left_this_period": "Остават %1$d за този период",
        "watch_refresh": "Обнови",
        "transfer_block_no_app_detail": "Първо инсталирайте приложението на часовника: отворете Play Store на часовника и инсталирайте OpenMultisport.",
        "setup_caption_code_required": "На следващата стъпка е необходим код за потвърждение.",
        "setup_review_code_hint": "Въведете кода за потвърждение за този акаунт.",
        "watch_connected_now": "Часовникът е свързан сега",
        "watch_details_note": "„Часовникът е свързан сега“ е „да“ само докато часовникът е в обхвата на Bluetooth или Wi-Fi на този телефон. За чекиране от китката това не е нужно.",
    },
    "hr": {
        "custody_choose_connected": "Povezan s ovim telefonom",
        "custody_choose_detail": "Ovaj telefon uparen je s više satova. Odaberite onaj na kojem treba biti kartica.",
        "custody_choose_away": "Nije povezan — preuzet će karticu kad se sljedeći put poveže",
        "custody_choose_unidentified": "Najprije otvorite OpenMultisport na ovom satu",
        "signin_keystore_note": "Token se čuva u Android Keystoreu. Ništa se ne šalje nikamo drugdje.",
        "code_description": "Kod za prijavu",
        "usage_visits": "%1$d posjeta",
        "watch_visits": "%1$d posjeta",
        "watch_left_this_period": "Preostalo %1$d u ovom razdoblju",
        "watch_refresh": "Osvježi",
        "transfer_block_no_app_detail": "Najprije instalirajte aplikaciju na sat: otvorite Trgovinu Play na satu i instalirajte OpenMultisport.",
        "setup_caption_code_required": "U sljedećem koraku bit će potreban kod za provjeru.",
        "setup_review_code_hint": "Unesite kod za provjeru za ovaj račun.",
        "watch_connected_now": "Sat je trenutno povezan",
        "watch_details_note": "„Sat je trenutno povezan“ vrijedi samo dok je sat u Bluetooth ili Wi-Fi dometu ovog telefona. Za prijavu sa zapešća to nije potrebno.",
    },
    "tr": {
        "custody_choose_connected": "Bu telefona bağlı",
        "custody_choose_detail": "Bu telefon birden fazla saatle eşlenmiş. Kartın bulunacağı saati seçin.",
        "custody_choose_away": "Bağlı değil — bir sonraki bağlantıda kartı alır",
        "custody_choose_unidentified": "Önce bu saatte OpenMultisport'u açın",
        "signin_keystore_note": "Belirteç Android Keystore'da saklanır. Başka hiçbir yere bir şey gönderilmez.",
        "code_description": "Giriş kodu",
        "usage_visits": "%1$d ziyaret",
        "watch_visits": "%1$d ziyaret",
        "watch_left_this_period": "Bu dönemde %1$d kaldı",
        "watch_refresh": "Yenile",
        "transfer_block_no_app_detail": "Önce saat uygulamasını yükleyin: saatinizde Play Store'u açıp OpenMultisport'u yükleyin.",
        "setup_caption_code_required": "Sonraki adımda bir doğrulama kodu gerekir.",
        "setup_review_code_hint": "Bu hesap için doğrulama kodunu girin.",
        "watch_connected_now": "Saat şu anda bağlı",
        "watch_details_note": "\"Saat şu anda bağlı\" yalnızca saat bu telefonun Bluetooth veya Wi-Fi menzilindeyken evet olur. Bileğinizden giriş yapmak için gerekli değildir.",
    },
}

# Brand words in the translated sentence. Longest match first, per language.
BRAND_SUBSTITUTIONS = {
    "cs": [
        ("na vašich Apple Watch", "na vašich hodinkách"), ("z vašich Apple Watch", "z vašich hodinek"), ("vašich Apple Watch", "vašich hodinek"), ("vaše Apple Watch", "vaše hodinky"),
        ("z Apple Watch", "z hodinek"), ("do Apple Watch", "do hodinek"), ("na Apple Watch", "na hodinkách"), ("Apple Watch", "hodinky"),
        ("iPhonu", "telefonu"), ("iPhonem", "telefonem"), ("iPhone", "telefon"),
    ],
    "sk": [
        ("na vašich Apple Watch", "na vašich hodinkách"), ("z vašich Apple Watch", "z vašich hodiniek"), ("vašich Apple Watch", "vašich hodiniek"), ("vaše Apple Watch", "vaše hodinky"),
        ("z Apple Watch", "z hodiniek"), ("do Apple Watch", "do hodiniek"), ("na Apple Watch", "na hodinkách"), ("Apple Watch", "hodinky"),
        ("iPhonu", "telefónu"), ("iPhonom", "telefónom"), ("iPhone", "telefón"),
    ],
    "bg": [
        ("Apple Watch", "часовника"), ("iPhone", "телефона"),
    ],
    "hr": [
        ("Apple Watcha", "sata"), ("Apple Watchu", "satu"), ("Apple Watchem", "satom"), ("na Apple Watch", "na satu"),
        ("s Apple Watch", "sa sata"), ("Apple Watch", "sat"),
        ("iPhoneu", "telefonu"), ("iPhonea", "telefona"), ("iPhoneom", "telefonom"), ("iPhone", "telefon"),
    ],
    "tr": [
        ("Apple Watch'unuzda", "saatinizde"), ("Apple Watch'unuza", "saatinize"), ("Apple Watch'unuz", "saatiniz"),
        ("Apple Watch'ta", "saatte"), ("Apple Watch'a", "saate"), ("Apple Watch'u", "saati"), ("Apple Watch'ı", "saati"),
        ("Apple Watch'un", "saatin"), ("Apple Watch'ınız", "saatiniz"), ("Apple Watch", "saat"),
        ("iPhone'unuzda", "telefonunuzda"), ("iPhone'unuza", "telefonunuza"), ("iPhone'unuzu", "telefonunuzu"), ("iPhone'unuz", "telefonunuz"),
        ("iPhone'da", "telefonda"), ("iPhone'a", "telefona"), ("iPhone'u", "telefonu"), ("iPhone", "telefon"),
    ],
}


def read_ios(lang: str) -> dict:
    """Parses `"key" = "value";` lines, with the same escapes .strings uses."""
    path = ROOT / "iosApp" / "Localizations" / f"{lang}.lproj" / "Localizable.strings"
    table = {}
    pattern = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";')
    for line in path.read_text(encoding="utf-8").splitlines():
        match = pattern.match(line.strip())
        if match:
            table[unescape_strings(match.group(1))] = unescape_strings(match.group(2))
    return table


def unescape_strings(text: str) -> str:
    return text.replace('\\"', '"').replace("\\n", "\n").replace("\\\\", "\\")


def read_android(module: str) -> list:
    """Every <string name="...">...</string> of the English table, in order."""
    path = ROOT / module / "src" / "main" / "res" / "values" / "strings.xml"
    entries = []
    for match in re.finditer(r'<string name="([a-z0-9_]+)"( translatable="false")?>(.*?)</string>', path.read_text(encoding="utf-8"), re.S):
        name, raw = match.group(1), match.group(3)
        if match.group(2):
            continue
        text = html.unescape(raw).replace("\\'", "'").replace("\\n", "\n").replace('\\"', '"')
        entries.append((name, text))
    return entries


def placeholders(text: str) -> list:
    """The Android format specs, in order: [('%1$s'), ('%2$d'), ...]."""
    return re.findall(r"%\d\$[sd]", text)


def to_ios_key_forms(text: str) -> list:
    """The iOS key candidates for an Android sentence: placeholder and brand rewrites."""
    specs = placeholders(text)
    bases = [text]
    if specs:
        as_at = text
        as_lld = text
        for spec in specs:
            as_at = as_at.replace(spec, "%@", 1)
            as_lld = as_lld.replace(spec, "%lld" if spec.endswith("d") else "%@", 1)
        bases = [as_at, as_lld]
    candidates = []
    for base in bases:
        for variant in ENGLISH_VARIANTS:
            candidate = base
            for old, new in variant:
                candidate = candidate.replace(old, new)
            if candidate not in candidates:
                candidates.append(candidate)
    return candidates


def to_android_value(translation: str, specs: list, lang: str) -> str:
    """Puts the Android format specs back, swaps the brand words, escapes for XML."""
    text = translation
    for spec in specs:
        text = re.sub(r"%@|%lld|%d", lambda _: spec, text, count=1)
    for old, new in BRAND_SUBSTITUTIONS.get(lang, []):
        text = text.replace(old, new)
    text = html.escape(text, quote=False)
    text = text.replace("'", "\\'").replace('"', '\\"').replace("\n", "\\n")
    return text


def main() -> int:
    total_hits = 0
    total = 0
    for module in MODULES:
        entries = read_android(module)
        for lang in LANGUAGES:
            table = read_ios(lang)
            lines = [
                '<?xml version="1.0" encoding="utf-8"?>',
                f"<!-- {lang}: generated by scripts/android-strings.py from iosApp/Localizations/{lang}.lproj.",
                "     Machine translation, needs native review; brand words swapped mechanically",
                "     (iPhone -> phone, Apple Watch -> watch). Do not edit by hand - edit the iOS",
                "     table or the English source and re-run the script. -->",
                "<resources>",
            ]
            hits = 0
            for name, text in entries:
                if name == "app_name" or name == "app_title":
                    continue
                translation = None
                # A manual sentence wins over a matched one: it is there
                # because the mechanical brand swap broke the grammar.
                manual = MANUAL.get(lang, {}).get(name)
                if manual is None:
                    for candidate in to_ios_key_forms(text):
                        if candidate in table:
                            translation = table[candidate]
                            break
                if translation is None:
                    if manual is None:
                        continue
                    hits += 1
                    escaped = html.escape(manual, quote=False).replace("'", "\\'").replace('"', '\\"')
                    lines.append(f'    <string name="{name}">{escaped}</string>')
                    continue
                hits += 1
                lines.append(f'    <string name="{name}">{to_android_value(translation, placeholders(text), lang)}</string>')
            lines.append("</resources>")
            lines.append("")
            out = ROOT / module / "src" / "main" / "res" / f"values-{lang}" / "strings.xml"
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_text("\n".join(lines), encoding="utf-8")
            total_hits += hits
            total += len(entries) - 2
            print(f"{module} {lang}: {hits}/{len(entries) - 2} translated")
    print(f"total: {total_hits}/{total}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
