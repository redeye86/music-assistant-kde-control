"""Translation tooling for the widget, without needing gettext installed.

  python tools/i18n.py extract   # update plasmoid/translations/template.pot (+ merge into *.po)
  python tools/i18n.py compile   # build contents/locale/<lang>/LC_MESSAGES/<domain>.mo
"""

from __future__ import annotations

import ast
import re
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / "plasmoid/package"
PO_DIR = ROOT / "plasmoid/translations"
DOMAIN = "plasma_applet_io.github.redeye86.musicassistant"

STR = r'"(?:[^"\\]|\\.)*"'
CALL = re.compile(rf"\b(i18nc?p?)\(\s*({STR})(?:\s*,\s*({STR}))?(?:\s*,\s*({STR}))?")


def _unquote(s: str) -> str:
    return ast.literal_eval(s)


def extract() -> list[tuple[str | None, str, str | None, str]]:
    """Return (context, msgid, msgid_plural, location) for every i18n call."""
    seen: dict[tuple[str | None, str], tuple[str | None, str, str | None, str]] = {}
    for path in sorted((PACKAGE / "contents").rglob("*.qml")):
        text = path.read_text(encoding="utf-8")
        for m in CALL.finditer(text):
            fn, a, b, c = m.group(1), m.group(2), m.group(3), m.group(4)
            line = text.count("\n", 0, m.start()) + 1
            loc = f"{path.relative_to(ROOT)}:{line}"
            ctx = plural = None
            if fn == "i18n":
                msgid = _unquote(a)
            elif fn == "i18nc":
                ctx, msgid = _unquote(a), _unquote(b)
            elif fn == "i18np":
                msgid, plural = _unquote(a), _unquote(b)
            else:  # i18ncp
                ctx, msgid, plural = _unquote(a), _unquote(b), _unquote(c)
            seen.setdefault((ctx, msgid), (ctx, msgid, plural, loc))
    return list(seen.values())


def _po_quote(s: str) -> str:
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def parse_po(path: Path) -> dict[tuple[str | None, str], list[str]]:
    """Minimal .po parser: {(ctx, msgid): [msgstr, msgstr[1], ...]}."""
    entries: dict[tuple[str | None, str], list[str]] = {}
    cur: dict[str, str] = {}
    key = None

    def flush() -> None:
        if "msgid" in cur and cur["msgid"]:
            strs = [cur[k] for k in sorted(k for k in cur if k.startswith("msgstr"))]
            entries[(cur.get("msgctxt"), cur["msgid"])] = strs
        cur.clear()

    for raw in path.read_text(encoding="utf-8").splitlines() + [""]:
        line = raw.strip()
        if not line:
            flush()
            key = None
            continue
        if line.startswith("#"):
            continue
        m = re.match(r"^(msgctxt|msgid_plural|msgid|msgstr(?:\[\d+\])?)\s+(\".*\")$", line)
        if m:
            key = m.group(1)
            if key == "msgid" and "msgid" in cur:
                flush()
            cur[key] = _unquote(m.group(2))
        elif line.startswith('"') and key:
            cur[key] += _unquote(line)
    return entries


def write_pot(messages) -> None:
    PO_DIR.mkdir(parents=True, exist_ok=True)
    out = [
        'msgid ""',
        'msgstr ""',
        '"Content-Type: text/plain; charset=UTF-8\\n"',
        "",
    ]
    for ctx, msgid, plural, loc in messages:
        out.append(f"#: {loc}")
        if ctx:
            out.append(f"msgctxt {_po_quote(ctx)}")
        out.append(f"msgid {_po_quote(msgid)}")
        if plural:
            out.append(f"msgid_plural {_po_quote(plural)}")
            out += ['msgstr[0] ""', 'msgstr[1] ""']
        else:
            out.append('msgstr ""')
        out.append("")
    (PO_DIR / "template.pot").write_text("\n".join(out), encoding="utf-8")


def merge_po(messages, po_path: Path) -> list[str]:
    """Rewrite a .po in template order, keeping existing translations. Returns missing ids."""
    existing = parse_po(po_path)
    header = existing.get((None, ""), None)
    head_lines = po_path.read_text(encoding="utf-8").split("\n\n", 1)[0]
    out = [head_lines, ""]
    missing = []
    for ctx, msgid, plural, loc in messages:
        strs = existing.get((ctx, msgid))
        out.append(f"#: {loc}")
        if ctx:
            out.append(f"msgctxt {_po_quote(ctx)}")
        out.append(f"msgid {_po_quote(msgid)}")
        if plural:
            out.append(f"msgid_plural {_po_quote(plural)}")
            strs = strs or ["", ""]
            for i, s in enumerate(strs[:2] + [""] * (2 - len(strs))):
                out.append(f"msgstr[{i}] {_po_quote(s)}")
        else:
            out.append(f"msgstr {_po_quote(strs[0] if strs else '')}")
        if not strs or not all(strs):
            missing.append(msgid)
        out.append("")
    del header
    po_path.write_text("\n".join(out), encoding="utf-8")
    return missing


def compile_mo(po_path: Path, mo_path: Path) -> int:
    entries = parse_po(po_path)
    catalog: dict[bytes, bytes] = {}
    for (ctx, msgid), strs in entries.items():
        if not all(strs):
            continue
        key = msgid
        # plural entries are stored as "singular\0plural"; we need the msgid_plural text,
        # which parse_po does not keep, so re-read it from the file
        catalog_key = ((ctx + "\x04") if ctx else "") + key
        catalog[catalog_key.encode()] = "\0".join(strs).encode()
    # plural keys need the plural msgid appended
    text = po_path.read_text(encoding="utf-8")
    for m in re.finditer(r'(?:msgctxt (".*")\n)?msgid (".*")\nmsgid_plural (".*")', text):
        ctx = _unquote(m.group(1)) if m.group(1) else None
        single, plural = _unquote(m.group(2)), _unquote(m.group(3))
        old = (((ctx + "\x04") if ctx else "") + single).encode()
        if old in catalog:
            catalog[old + b"\0" + plural.encode()] = catalog.pop(old)
    catalog[b""] = (
        b"Content-Type: text/plain; charset=UTF-8\nPlural-Forms: nplurals=2; plural=(n != 1);\n"
    )
    keys = sorted(catalog)
    ids = b""
    strs = b""
    offsets = []
    for k in keys:
        offsets.append((len(ids), len(k), len(strs), len(catalog[k])))
        ids += k + b"\0"
        strs += catalog[k] + b"\0"
    n = len(keys)
    keystart = 7 * 4 + 16 * n
    valuestart = keystart + len(ids)
    koffsets: list[int] = []
    voffsets: list[int] = []
    for o1, l1, o2, l2 in offsets:
        koffsets += [l1, o1 + keystart]
        voffsets += [l2, o2 + valuestart]
    data = struct.pack("Iiiiiii", 0x950412DE, 0, n, 7 * 4, 7 * 4 + n * 8, 0, 0)
    data += struct.pack(f"{len(koffsets)}i", *koffsets)
    data += struct.pack(f"{len(voffsets)}i", *voffsets)
    data += ids + strs
    mo_path.parent.mkdir(parents=True, exist_ok=True)
    mo_path.write_bytes(data)
    return n - 1


def main() -> int:
    cmd = sys.argv[1] if len(sys.argv) > 1 else "compile"
    if cmd == "extract":
        messages = extract()
        write_pot(messages)
        print(f"{len(messages)} messages -> {PO_DIR / 'template.pot'}")
        for po in sorted(PO_DIR.glob("*.po")):
            missing = merge_po(messages, po)
            print(f"{po.name}: {len(missing)} untranslated")
            for m in missing:
                print(f"   - {m}")
        return 0
    if cmd == "compile":
        for po in sorted(PO_DIR.glob("*.po")):
            lang = po.stem
            mo = PACKAGE / "contents/locale" / lang / "LC_MESSAGES" / f"{DOMAIN}.mo"
            n = compile_mo(po, mo)
            print(f"{po.name}: {n} messages -> {mo.relative_to(ROOT)}")
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main())
