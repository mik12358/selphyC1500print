#!/usr/bin/env python3
"""Writes the "What's new" section of the showcase page (docs/index.html) from CHANGELOG.md, so the
news are written once. Needs only Python.

    python3 scripts/make-whats-new.py            (writes the page)
    python3 scripts/make-whats-new.py --check    (exit status 1 if the page is behind)

Each version with something new has a "### Highlights" part, first in its section of the CHANGELOG:

    ### Highlights
    Every sheet its own layout, and a printer that says what it needs.

    - **Title**: one sentence. [See how](https://mik12358.github.io/selphyC1500print/#layouts)

The first line is the headline; what comes before its first comma also goes in the link at the top
of the page. Versions are grouped by their first two numbers: a later x.y.z may add items, without
a headline. Only sections with a number and a date are read ("[2.4.0] - 2027-01-16"), never
"[Unreleased]" or "[2.4.0, in development]". ART has the picture of an item, by the part of the page it links to.
"""
import re
import sys
from datetime import date
from html import escape
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PAGE = ROOT / "docs" / "index.html"
SITE = "https://mik12358.github.io/selphyC1500print/"
RELEASES = "https://github.com/mik12358/selphyC1500print/releases"


def photo(name):
    return f'<div style="background-image:url(images/proof-{name}-with.jpg)"></div>'


def picture(name, position="center", size="cover"):
    return f'<div class="news-art" style="background-image:url(images/{name});background-position:{position};background-size:{size}"></div>'


ART = {
    "layouts": '<div class="news-art">'
               f'<div class="sheet one" style="--r:-2deg">{photo("portrait-leaves")}</div>'
               f'<div class="sheet two" style="--r:1deg">{photo("landscape")}{photo("market")}</div>'
               f'<div class="sheet four" style="--r:-1deg">{photo("portrait-flowers")}{photo("portrait-leaves")}'
               f'{photo("portrait-leaves")}{photo("portrait-flowers")}</div></div>',
    "printer": '<div class="news-art"><blockquote><small>Something is needed</small>'
               'The paper cassette is missing: put it back.</blockquote></div>',
    "queue": picture("print-queue.png", "left bottom", "165%"),
    "adjust": picture("adjusted-portrait-leaves.jpg", "center 60%"),
    "test-sheet": picture("test-sheet.jpg", "center top"),
}


def versions(changelog):
    """The groups of versions with highlights, newest first: number, date, headline, items."""
    groups = {}
    sections = re.findall(r"^## \[(\d+\.\d+)\.(\d+)\] - (\d{4}-\d\d-\d\d)\n(.*?)(?=^## \[|\Z)", changelog, re.M | re.S)
    for number, patch, day, body in sections:
        found = re.search(r"^### Highlights\n(.*?)(?=^### |\Z)", body, re.M | re.S)
        if not found:
            if patch == "0" and tuple(map(int, number.split("."))) >= (2, 0):
                sys.exit(f"CHANGELOG.md: {number}.0 has no Highlights")
            continue
        headline, _, items = ("\n" + found.group(1)).partition("\n- ")
        group = groups.setdefault(number, {"number": number, "items": []})
        if headline.strip():
            group["headline"] = " ".join(headline.split())
            group["date"] = date.fromisoformat(day)
        new = []
        for item in items.split("\n- "):
            item = " ".join(item.split())
            link = re.search(r" \[[^\]]+\]\(" + re.escape(SITE) + r"#([\w-]+)\)$", item)
            text = item[:link.start()] if link else item
            title, rest = re.fullmatch(r"\*\*(.+?)\*\*(.*)", text).groups()
            new.append((title, rest, link.group(1) if link else None))
        group["items"] = new + group["items"]   # the sections go from the newest to the oldest
    for group in groups.values():
        if "headline" not in group:
            sys.exit(f"CHANGELOG.md: the Highlights of {group['number']} have no headline")
    return sorted(groups.values(), key=lambda g: tuple(map(int, g["number"].split("."))), reverse=True)


def day(d):
    return f"{d.day} {d:%B %Y}"


def card(title, rest, anchor):
    sentence = rest.lstrip(": ,")
    sentence = sentence[:1].upper() + sentence[1:]
    inside = (ART.get(anchor, "") + f'<div class="news-text"><h3>{escape(title)}</h3><p>{escape(sentence)}</p>'
              + ('<span class="more">See how ›</span>' if anchor else "") + "</div>")
    return f'      <a class="news-item" href="#{anchor}">{inside}</a>' if anchor else f'      <div class="news-item">{inside}</div>'


def row(group):
    lines = []
    for title, rest, anchor in group["items"]:
        name = f"<strong>{escape(title)}</strong>"
        lines.append(f'          <li>{name}{escape(rest)}' + (f' <a href="#{anchor}">See how</a>' if anchor else "") + "</li>")
    return "\n".join([
        "      <details>",
        f'        <summary><b>{group["number"]}</b><time datetime="{group["date"]}">{day(group["date"])}</time>'
        f'<span>{escape(group["headline"])}</span></summary>',
        "        <ul>", *lines, "        </ul>", "      </details>"])


def section(groups):
    newest, older = groups[0], groups[1:]
    pairs = " pairs" if len(newest["items"]) in (2, 4) else ""
    return "\n".join([
        '<section id="whats-new">', '  <div class="wrap">', '    <div class="center">',
        '      <p class="eyebrow">What\'s new</p>', f'      <h2>New in {newest["number"]}.</h2>',
        f'      <p class="lead">{escape(newest["headline"])}</p>',
        f'      <p class="fine">{day(newest["date"])}</p>', "    </div>",
        f'    <div class="news-now{pairs}">', *(card(*item) for item in newest["items"]), "    </div>",
        '    <div class="news-old">', *map(row, older), "    </div>",
        f'    <p class="news-more"><a href="{RELEASES}">Every version, fixes included, on GitHub ›</a></p>',
        "  </div>", "</section>"])


def pill(groups):
    short = groups[0]["headline"].split(",")[0].rstrip(".")
    return f'    <a class="new-pill" href="#whats-new"><b>New in {groups[0]["number"]}</b>{escape(short)} <i>›</i></a>'


def fill(page, mark, content):
    page, n = re.subn(rf"(<!-- {mark}: [^\n]*-->\n).*?([ ]*<!-- /{mark} -->)", lambda m: m[1] + content + "\n" + m[2], page, flags=re.S)
    if n != 1:
        sys.exit(f"docs/index.html: {n} places marked {mark}, expected 1")
    return page


def main():
    groups = versions((ROOT / "CHANGELOG.md").read_text())
    before = PAGE.read_text()
    after = fill(fill(before, "new-pill", pill(groups)), "whats-new", section(groups))
    problems = [f"no part #{a} in the page" for g in groups for _, _, a in g["items"] if a and f'id="{a}"' not in after]
    problems += [f"no picture docs/{i}" for i in set(re.findall(r"url\((images/[^)]+)\)", section(groups)))
                 if not (ROOT / "docs" / i).is_file()]
    if "--check" in sys.argv and after != before:
        problems.append("docs/index.html is behind CHANGELOG.md: run scripts/make-whats-new.py")
    for problem in problems:
        print(problem)
    if "--check" not in sys.argv and not problems:
        PAGE.write_text(after)
    print(f"what's new: {len(groups)} versions, newest {groups[0]['number']}, {len(problems)} problems")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
