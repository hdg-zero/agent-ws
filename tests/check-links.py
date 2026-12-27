#!/usr/bin/python3 -I
"""Vérifie les liens internes de la documentation et du site : fichiers et ancres.

Usage : tests/check-links.py
"""

import re
import sys
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parent.parent
FENCE = re.compile(r"^\s*```.*?^\s*```\s*$", re.M | re.S)
LINK = re.compile(r"\]\(([^)\s]+)\)")


class Page(HTMLParser):
    def __init__(self, text):
        super().__init__()
        self.links, self.anchors = [], set()
        self.feed(text)

    def handle_starttag(self, tag, attrs):
        for name, value in attrs:
            if name in ("href", "src") and value:
                self.links.append(value)
            elif name == "id":
                self.anchors.add(value)


def slug(title):
    """Ancre produite par GitHub pour un titre."""
    title = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", title).strip().lower()
    return re.sub(r"[^\w\- ]", "", title).replace(" ", "-")


def parse(path):
    text = path.read_text(encoding="utf-8")
    if path.suffix == ".html":
        page = Page(text)
        return page.links, page.anchors
    text = FENCE.sub("", text)
    anchors = {slug(title) for title in re.findall(r"^#{1,6} (.+)$", text, re.M)}
    return LINK.findall(text) + Page(re.sub(r"`[^`\n]*`", "", text)).links, anchors


def main():
    files = [*ROOT.glob("*.md"), *ROOT.glob("docs/**/*.md"), *ROOT.glob("site/**/*.html")]
    count, errors = 0, []
    for file in sorted(files):
        for link in parse(file)[0]:
            url = urlsplit(link)
            if url.scheme or url.netloc:
                continue
            count += 1
            target = (file.parent / unquote(url.path)).resolve() if url.path else file
            if target.is_dir() and file.suffix == ".html":
                target /= "index.html"
            where = f"{file.relative_to(ROOT)} : {link}"
            if not target.exists():
                errors.append(f"{where} (fichier introuvable)")
            elif url.fragment and unquote(url.fragment) not in parse(target)[1]:
                errors.append(f"{where} (ancre introuvable)")
    for error in errors:
        print(f"❌ {error}", file=sys.stderr)
    if not errors:
        print(f"✓ {count} liens internes valides dans {len(files)} fichiers.")
    return 1 if errors else 0


sys.exit(main())
