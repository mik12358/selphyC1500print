#!/usr/bin/env python3
"""The checks of LocalizationTests that need no Mac: every literal passed to tr(), trf(), one: or
other: has an Italian entry, no entry is unused, and both sides have the same placeholders.

    python3 scripts/check-translations.py      (exit status 1 on any problem)
"""
import re
import sys
from pathlib import Path

SOURCES = Path(__file__).resolve().parent.parent / "Sources" / "SELPHYCP1500Print"
LITERAL = r'"((?:[^"\\]|\\.)*)"'
CALLS = [re.compile(prefix + LITERAL) for prefix in (r"\btr\(", r"\btrf\(", r"\bone: ", r"\bother: ")]
ENTRY = re.compile(r"^\s*" + LITERAL + r':\s*' + LITERAL + r",?\s*$", re.M)
PLACEHOLDER = re.compile(r"%(?:\.\d+)?[@dfs]")


def main():
    used = set()
    for file in SOURCES.glob("*.swift"):
        if file.name != "ItalianStrings.swift":
            text = file.read_text()
            for call in CALLS:
                used.update(m.group(1) for m in call.finditer(text))
    table = dict(ENTRY.findall((SOURCES / "ItalianStrings.swift").read_text()))
    problems = [f"missing Italian entry: {k}" for k in sorted(used - table.keys())]
    problems += [f"entry not used by the code: {k}" for k in sorted(table.keys() - used)]
    problems += [f"placeholders differ: {k}" for k, v in sorted(table.items())
                 if PLACEHOLDER.findall(k) != PLACEHOLDER.findall(v)]
    for problem in problems:
        print(problem)
    print(f"translations: {len(used)} strings, {len(table)} entries, {len(problems)} problems")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
