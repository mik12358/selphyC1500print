#!/usr/bin/env python3
"""Facts written in more than one place agree: the photo roles and chart variants of the app and of
validation/make_run_plan.py, the number of sheets in the procedure, the test pictures shipped and
checked. Needs no Mac.

    python3 scripts/check-consistency.py      (exit status 1 on any problem)
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "validation"))
import make_run_plan  # noqa: E402

SOURCES = ROOT / "Sources" / "SELPHYCP1500Print"


def swift_cases(text, enum):
    """name -> raw value of the cases of a String enum."""
    body = re.search(r"enum " + enum + r"\b[^{]*\{(.*?)\n\}", text, re.S).group(1)
    cases = {}
    for line in re.findall(r"^\s*case ([^\n(]+)$", body, re.M):
        for item in line.split(","):
            name, _, raw = item.partition("=")
            name = name.strip()
            if re.fullmatch(r"\w+", name):
                cases[name] = raw.strip().strip('"') or name
    return cases


def main():
    problems = []
    session = (SOURCES / "ValidationSession.swift").read_text()
    roles = swift_cases(session, "PhotoRole")
    offered = re.search(r"static let allCases: \[PhotoRole\] = \[([^\]]*)\]", session).group(1)
    photos = [roles[n.strip().lstrip(".")] for n in offered.split(",")]
    if photos != make_run_plan.PHOTOS:
        problems.append(f"photo roles: app {photos}, make_run_plan.py {make_run_plan.PHOTOS}")

    variants = list(swift_cases((SOURCES / "ValidationReport.swift").read_text(), "ChartVariant").values())
    python_variants = [v for v, _, _ in make_run_plan.CHART_VARIANTS]
    if variants != python_variants:
        problems.append(f"chart variants: app {variants}, make_run_plan.py {python_variants}")

    sheets = len(make_run_plan.plan(1))
    if sheets != len(variants) + len(photos):
        problems.append(f"make_run_plan.py makes {sheets} sheets, expected {len(variants) + len(photos)}")
    procedure = (ROOT / "Documentation" / "PHYSICAL_VALIDATION.md").read_text()
    stated = re.search(r"## Variants \((\d+) sheets\)", procedure)
    if not stated or int(stated.group(1)) != sheets:
        problems.append(f"PHYSICAL_VALIDATION.md states {stated.group(1) if stated else 'no'} sheets, the plan has {sheets}")

    builtin = (SOURCES / "BuiltInTestPhotos.swift").read_text()
    verify = (ROOT / "scripts" / "verify-app.sh").read_text()
    for name in photos:
        role = next(k for k, v in roles.items() if v == name)
        file = re.search(r"case \." + role + r': "([^"]+)"', builtin).group(1)
        if not (ROOT / "Packaging" / "TestPhotos" / file).is_file():
            problems.append(f"missing test picture {file}")
        if file.removesuffix(".png") + ":" not in verify:
            problems.append(f"verify-app.sh does not check {file}")
        if f"`{file}`" not in (ROOT / "Packaging" / "TestPhotos" / "CREDITS.md").read_text():
            problems.append(f"CREDITS.md does not list {file}")

    for problem in problems:
        print(problem)
    print(f"consistency: {len(photos)} photo roles, {len(variants)} chart variants, {sheets} sheets, {len(problems)} problems")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
