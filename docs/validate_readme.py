#!/usr/bin/env python3
"""Validate README structure and bundled SVG assets using the Python stdlib."""
from html.parser import HTMLParser
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
ERRORS = []


def require(condition, message):
    if not condition:
        ERRORS.append(message)


class ReadmeHTML(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.details = 0
        self.summaries = 0
        self.rows = []
        self.stack = []
        self.links = []

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag in {"details", "summary", "table", "tr", "td"}:
            self.stack.append(tag)
        if tag == "details":
            self.details += 1
        if tag == "summary":
            self.summaries += 1
        if tag == "tr":
            self.rows.append(0)
        if tag == "td" and self.rows:
            self.rows[-1] += 1
        for key in ("href", "src"):
            if key in attrs:
                self.links.append(attrs[key])
        if tag == "img":
            require(bool(attrs.get("alt")), "Image is missing alternative text")
        require(tag != "script", "README cannot rely on JavaScript")

    def handle_endtag(self, tag):
        if tag in {"details", "summary", "table", "tr", "td"}:
            require(bool(self.stack) and self.stack[-1] == tag, f"Unbalanced HTML: {tag}")
            if self.stack:
                self.stack.pop()


def validate():
    text = (ROOT / "README.md").read_text()
    require(text.count("```") % 2 == 0, "Unbalanced Markdown code fences")
    parser = ReadmeHTML()
    parser.feed(re.sub(r"```.*?```", "", text, flags=re.S))
    require(not parser.stack, f"Unclosed HTML: {parser.stack}")
    require(parser.details == parser.summaries == 5, "README must contain five accordions")
    require(parser.rows == [3, 3], f"Feature grid must have two rows of three: {parser.rows}")
    require("```mermaid\nflowchart" in text, "Missing Mermaid architecture flowchart")
    headings = {
        re.sub(r"[^\w\- ]", "", h.lower()).replace(" ", "-")
        for h in re.findall(r"^#{1,6} (.+)$", text, re.M)
    }
    markdown_links = re.findall(r"!?\[[^\]]*\]\(([^\s)]+)\)", text)
    for link in parser.links + markdown_links:
        if re.match(r"^[a-zA-Z][a-zA-Z0-9+.-]*:", link):
            require(link.startswith("https://"), f"Non-HTTPS external resource: {link}")
            continue
        path, _, fragment = link.partition("#")
        if path:
            require((ROOT / path).exists(), f"Missing local link: {path}")
        elif fragment:
            require(fragment in headings, f"Missing README anchor: {fragment}")
    require("build/JustSay-Public.dmg" not in text, "Outdated public artifact path")
    require("build/JustSay-Company.dmg" not in text, "Outdated company artifact path")
    require("Privacy & Security" in text and "Open Anyway" in text, "Missing supported Gatekeeper guide")
    ns = "{http://www.w3.org/2000/svg}"
    for name, size in (("hero-banner.svg", ("1200", "340")), ("hud-preview.svg", ("1200", "320"))):
        root = ET.parse(ROOT / "docs/assets" / name).getroot()
        require(root.tag == ns + "svg", f"{name}: root is not SVG")
        require((root.get("width"), root.get("height")) == size, f"{name}: wrong dimensions")
        require(root.find(ns + "title") is not None and root.find(ns + "desc") is not None, f"{name}: missing accessible description")
        require(bool(root.findall(".//" + ns + "animate")), f"{name}: missing SVG animation")
        require("prefers-reduced-motion" in ET.tostring(root, encoding="unicode"), f"{name}: missing reduced-motion fallback")
        ids = [element.get("id") for element in root.iter() if element.get("id")]
        require(len(ids) == len(set(ids)), f"{name}: duplicate IDs")
        for element in root.iter():
            require(element.tag not in {ns + "script", ns + "foreignObject"}, f"{name}: active/embedded HTML content")
            for key, value in element.attrib.items():
                require(not key.lower().startswith("on"), f"{name}: script event attribute")
                if key.endswith("href"):
                    require(value.startswith("#"), f"{name}: external resource")
    if ERRORS:
        print("FAIL\n" + "\n".join(f"- {error}" for error in ERRORS))
        return 1
    print("PASS: five accordions, 2×3 grid, anchors/local links, Mermaid block, image alt text, artifact paths, Gatekeeper guide, two accessible animated SVGs with reduced-motion fallbacks")
    return 0


if __name__ == "__main__":
    sys.exit(validate())
