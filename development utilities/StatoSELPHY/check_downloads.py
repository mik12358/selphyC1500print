#!/usr/bin/env python3
"""Checks the download history written by Stato SELPHY in the workflow."""
import json
import sys


def load(path):
    with open(path, encoding="utf-8") as file:
        return json.load(file)


if sys.argv[1] == "--reopened":
    before, after = load(sys.argv[2])["readings"], load(sys.argv[3])["readings"]
    assert after[:len(before)] == before, "opening the app again changed the old readings"
    print(f"reopened: {len(before)} readings kept, {len(after) - len(before)} added from GitHub")
    sys.exit()

releases, history = load(sys.argv[1]), load(sys.argv[2])
expected = {r["tag_name"]: sum(a["download_count"] for a in r["assets"] if a["name"].endswith(".zip")) for r in releases}
readings = history["readings"]
assert [r["total"] for r in readings[:3]] == [355, 378, 423], "the first readings are not there"
assert len(readings) > 3, "nothing was read"
assert readings[-1]["counts"] == expected and readings[-1]["total"] == sum(expected.values()), "wrong counts"
with open(sys.argv[3], encoding="utf-8-sig", newline="") as file:
    rows = file.read().split("\r\n")
assert rows[0] == "Lettura;Versione;Uscita;Download" and rows[-1] == ""
assert len(rows) - 2 == sum(len(r["counts"]) + 1 for r in readings), "lines missing in the CSV"
assert rows[-2].endswith(f";Totale;;{sum(expected.values())}")
print(f"{len(readings)} readings, {len(expected)} versions, {sum(expected.values())} downloads")
