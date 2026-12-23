#!/usr/bin/env python3
"""Write the picker catalog to Sources/ThyraCore/SymbolData.swift."""

from pathlib import Path
from urllib.request import urlopen
import xml.etree.ElementTree as ET

UNICODE = "https://www.unicode.org/Public/18.0.0"
CLDR = "https://raw.githubusercontent.com/unicode-org/cldr/release-49/common"

# Include common text presentation forms even when there is also an emoji form.
BLOCKS = (
    (0x2190, 0x21FF, "arrow"),
    (0x2200, 0x22FF, "math"),
    (0x20A0, 0x20CF, "currency"),
    (0x2500, 0x257F, "box drawing"),
    (0x0370, 0x03FF, "greek"),
)
COMMON = {
    "⌘": ("command key", "cmd keyboard place of interest"),
    "⌥": ("option key", "alt keyboard"),
    "⇧": ("shift key", "arrow keyboard"),
    "⌃": ("control key", "ctrl keyboard caret"),
    "⏎": ("return key", "enter keyboard"),
    "⎋": ("escape key", "esc keyboard"),
    "⇥": ("tab key", "arrow keyboard"),
    "⌫": ("delete key", "backspace keyboard"),
    "⌦": ("forward delete key", "keyboard"),
    "✓": ("check mark", "checkmark tick correct"),
    "✔": ("heavy check mark", "checkmark tick correct"),
    "✗": ("ballot x", "cross check wrong"),
    "♥": ("heart suit", "love"),
    "♡": ("white heart suit", "outline love"),
    "★": ("black star", "favorite"),
    "☆": ("white star", "outline favorite"),
    "€": ("euro sign", "currency money"),
    "$": ("dollar sign", "currency money"),
    "£": ("pound sign", "sterling currency money"),
    "¥": ("yen sign", "yuan currency money"),
    "¢": ("cent sign", "currency money"),
    "¤": ("currency sign", "money"),
    "×": ("multiplication sign", "math times"),
    "÷": ("division sign", "math divide"),
    "±": ("plus-minus sign", "math"),
    "²": ("superscript two", "math squared"),
    "³": ("superscript three", "math cubed"),
    "°": ("degree sign", "temperature angle"),
    "•": ("bullet", "dot list"),
    "—": ("em dash", "punctuation"),
    "–": ("en dash", "punctuation"),
    "…": ("ellipsis", "punctuation dots"),
    "©": ("copyright sign", ""),
    "®": ("registered sign", "trademark"),
    "™": ("trade mark sign", "trademark"),
}


def fetch(url):
    with urlopen(url) as response:
        return response.read()


def annotations():
    names, keywords = {}, {}
    for directory in ("annotationsDerived", "annotations"):
        root = ET.fromstring(fetch(f"{CLDR}/{directory}/en.xml"))
        for entry in root.findall(".//annotation"):
            text = entry.text.strip()
            if text == "↑↑↑":
                continue
            target = names if entry.get("type") == "tts" else keywords
            target[entry.get("cp")] = text
    return names, keywords


def emoji_rows():
    names, keywords = annotations()
    for line in fetch(f"{UNICODE}/emoji/emoji-test.txt").decode().splitlines():
        if not line or line.startswith("#"):
            continue
        codepoints, status = line.split("#", 1)[0].split(";")
        if status.strip() not in ("fully-qualified", "component"):
            continue
        glyph, _, name = line.split("#", 1)[1].split(maxsplit=2)
        key = glyph.replace("\uFE0F", "")
        yield codepoints.strip(), names.get(key, name), keywords.get(key, "")


def symbol_rows():
    for glyph, (name, keywords) in COMMON.items():
        yield f"{ord(glyph):04X}", name, keywords
    names = {}
    for line in fetch(f"{UNICODE}/ucd/UnicodeData.txt").decode().splitlines():
        code, name, category, *_ = line.split(";")
        if not category.startswith("M"):
            names[int(code, 16)] = name.lower()
    for start, end, keyword in BLOCKS:
        for code in range(start, end + 1):
            if code in names and chr(code) not in COMMON:
                yield f"{code:04X}", names[code], keyword


def compact_emoji(rows):
    """Collapse only complete, exactly reproducible runs of five skin tones."""
    tones = ("light", "medium-light", "medium", "medium-dark", "dark")
    rows = list(rows)
    i = 0
    while i < len(rows):
        codes, name, keywords = rows[i]
        if "1F3FB" in codes and "light skin tone" in name:
            pattern = codes.replace("1F3FB", "{code}"), name.replace("light skin tone", "{tone}")
            tags = [k for k in keywords.split(" | ") if k != "light skin tone"]
            variants = []
            for j, tone in enumerate(tones):
                label = tone + " skin tone"
                variants.append((pattern[0].replace("{code}", f"{0x1F3FB + j:X}"),
                                 pattern[1].replace("{tone}", label), " | ".join(sorted(tags + [label]))))
            if variants == rows[i:i + len(tones)]:
                yield (*pattern, " | ".join(tags))
                i += len(tones)
                continue
        yield rows[i]
        i += 1


def swift_rows(rows):
    lines = []
    for codepoints, name, keywords in rows:
        line = "\t".join((codepoints, name, keywords)).rstrip("\t")
        lines.append(line.replace("\\", "\\\\").replace('"""', '\\"\\"\\"'))
    return "\n".join(lines)


def main():
    output = Path(__file__).resolve().parents[1] / "Sources/ThyraCore/SymbolData.swift"
    output.write_text(f'''// Generated by scripts/generate-symbols.py using Unicode Emoji 18.0, CLDR 49,
// and Unicode character names. See assets/Unicode-LICENSE.txt.
enum SymbolData {{
    static let emojiPatterns = """
{swift_rows(compact_emoji(emoji_rows()))}
"""

    static let common = """
{swift_rows(symbol_rows())}
"""
}}
''', encoding="utf-8")


if __name__ == "__main__":
    main()
