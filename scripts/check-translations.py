#!/usr/bin/env python3
"""The checks of LocalizationTests that need no Mac: every literal passed to tr(), trf(), one: or
other: has an entry in every language, no entry is unused or written twice, and both sides have the
same placeholders.

    python3 scripts/check-translations.py      (exit status 1 on any problem)
"""
import re
import sys
from pathlib import Path

SOURCES = Path(__file__).resolve().parent.parent / "Sources" / "SELPHYCP1500Print"
TABLES = {name: f"{name}Strings.swift" for name in ("Italian", "German", "French", "Spanish")}
LITERAL = r'"((?:[^"\\]|\\.)*)"'
CALLS = [re.compile(prefix + LITERAL) for prefix in (r"\btr\(", r"\btrf\(", r"\bone: ", r"\bother: ")]
ENTRY = re.compile(r"^\s*" + LITERAL + r':\s*' + LITERAL + r",?\s*$", re.M)
PLACEHOLDER = re.compile(r"%(?:\+?\.\d+)?[@dfs]|%%")
# In a text with placeholders every other % is a mistake: String(format:) would read what follows it.
FORMAT = re.compile(r"%(?:\+?\.\d+)?[@dfs]")


def problems_of(language, entries, used):
    table = dict(entries)
    keys = [k for k, _ in entries]
    yield from (f"{language}: missing entry: {k}" for k in sorted(used - table.keys()))
    yield from (f"{language}: entry not used by the code: {k}" for k in sorted(table.keys() - used))
    yield from (f"{language}: entry written twice: {k}" for k in sorted({k for k in keys if keys.count(k) > 1}))
    for key, text in sorted(table.items()):
        if not text:
            yield f"{language}: empty entry: {key}"
        if PLACEHOLDER.findall(key) != PLACEHOLDER.findall(text):
            yield f"{language}: placeholders differ: {key}"
        elif FORMAT.search(key) and "%" in PLACEHOLDER.sub("", text):
            yield f"{language}: a % that is not a placeholder: {key}"


def main():
    used = set()
    for file in SOURCES.glob("*.swift"):
        if file.name not in TABLES.values():
            text = file.read_text()
            for call in CALLS:
                used.update(m.group(1) for m in call.finditer(text))
    problems = []
    for language, name in TABLES.items():
        problems += problems_of(language, ENTRY.findall((SOURCES / name).read_text()), used)
    for problem in problems:
        print(problem)
    print(f"translations: {len(used)} strings in {len(TABLES)} languages, {len(problems)} problems")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
