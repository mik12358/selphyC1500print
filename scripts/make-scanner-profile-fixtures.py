#!/usr/bin/env python3
"""Writes two small scanner profiles for the tests of the scanner-profile self-check.

Both carry their own measurements in a `targ` tag, as ArgyllCMS profiles do: the reference XYZ of
a ColorChecker Classic (before November 2014) and the RGB a synthetic scanner gives for each patch
(gamma-encoded, like a VueScan TIFF, with a little deterministic noise).

- scanner-shaper.icc: gamma curves and matrix that describe that scanner: it reproduces its own
  measurements (dE00 well under 1).
- scanner-matrix-only.icc: identity curves and the least-squares matrix fitted to the encoded RGB,
  the mistake of the owner's first profile: it cannot reproduce its own measurements.

Run with Python 3 and NumPy: python3 scripts/make-scanner-profile-fixtures.py
"""
import csv
import pathlib
import struct

import numpy as np

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "Tests" / "Fixtures"
D50 = np.array([0.9642, 1.0, 0.8249])
# ProPhoto RGB primaries (D50): every ColorChecker patch has positive linear values.
SCANNER = np.array([[0.7977, 0.1352, 0.0313], [0.2880, 0.7119, 0.0001], [0.0, 0.0, 0.8249]])
GAMMA = 2.2


def lab_to_xyz(lab):
    L, a, b = lab
    fy = (L + 16) / 116
    fx, fz = fy + a / 500, fy - b / 200

    def inv(t):
        return t ** 3 if t ** 3 > 216 / 24389 else (116 * t - 16) / (24389 / 27)
    return np.array([inv(fx), inv(fy), inv(fz)]) * D50


def s15(v):
    return struct.pack(">i", int(round(v * 65536)))


def xyz_tag(xyz):
    return b"XYZ " + b"\0" * 4 + b"".join(s15(v) for v in xyz)


def curv(gamma):
    if gamma is None:
        return b"curv" + b"\0" * 4 + struct.pack(">I", 0)
    return b"curv" + b"\0" * 4 + struct.pack(">I", 1) + struct.pack(">H", int(round(gamma * 256))) + b"\0\0"


def text(s):
    return b"text" + b"\0" * 4 + s.encode("ascii") + b"\0"


def desc(s):
    ascii_ = s.encode("ascii") + b"\0"
    return (b"desc" + b"\0" * 4 + struct.pack(">I", len(ascii_)) + ascii_
            + struct.pack(">II", 0, 0) + struct.pack(">HB", 0, 0) + b"\0" * 67)


def profile(name, matrix, gamma, targ):
    columns = matrix.T  # rXYZ, gXYZ, bXYZ are the matrix columns
    trc = curv(gamma)
    tags = [(b"desc", desc(name)), (b"cprt", text("No copyright, test fixture")), (b"wtpt", xyz_tag(D50)),
            (b"rXYZ", xyz_tag(columns[0])), (b"gXYZ", xyz_tag(columns[1])), (b"bXYZ", xyz_tag(columns[2])),
            (b"rTRC", trc), (b"gTRC", trc), (b"bTRC", trc), (b"targ", text(targ))]
    offset = 128 + 4 + 12 * len(tags)
    table, body = b"", b""
    for signature, data in tags:
        while (offset + len(body)) % 4:
            body += b"\0"
        table += signature + struct.pack(">II", offset + len(body), len(data))
        body += data
    while len(body) % 4:
        body += b"\0"
    size = offset + len(body)
    header = (struct.pack(">I", size) + b"\0" * 4 + struct.pack(">I", 0x02100000) + b"scnrRGB XYZ "
              + struct.pack(">6H", 2026, 11, 28, 0, 0, 0) + b"acspAPPL" + b"\0" * 4 + b"\0" * 8 + b"\0" * 8
              + struct.pack(">I", 0) + b"".join(s15(v) for v in D50) + b"\0" * 4 + b"\0" * 16 + b"\0" * 28)
    assert len(header) == 128
    return header + struct.pack(">I", len(tags)) + table + body


def main():
    rows = list(csv.DictReader(open(ROOT / "validation" / "references" / "classic-before-2014.csv")))
    xyz = np.array([lab_to_xyz((float(r["L"]), float(r["a"]), float(r["b"]))) for r in rows])
    linear = xyz @ np.linalg.inv(SCANNER).T
    assert linear.min() > 0 and linear.max() < 1
    rng = np.random.default_rng(1500)
    encoded = np.clip(linear ** (1 / GAMMA) + rng.normal(0, 0.002, linear.shape), 0, 1)

    lines = ["CTI3", "", 'DESCRIPTOR "Synthetic scanner, ColorChecker Classic before November 2014"',
             'ORIGINATOR "make-scanner-profile-fixtures.py"', 'DEVICE_CLASS "INPUT"', 'COLOR_REP "XYZ_RGB"', "",
             "NUMBER_OF_FIELDS 7", "BEGIN_DATA_FORMAT", "SAMPLE_ID XYZ_X XYZ_Y XYZ_Z RGB_R RGB_G RGB_B", "END_DATA_FORMAT",
             "", "NUMBER_OF_SETS 24", "BEGIN_DATA"]
    for i, (x, r) in enumerate(zip(xyz * 100, encoded * 100)):
        lines.append(f"A{i + 1:02d} {x[0]:.5f} {x[1]:.5f} {x[2]:.5f} {r[0]:.5f} {r[1]:.5f} {r[2]:.5f}")
    lines += ["END_DATA", ""]
    targ = "\n".join(lines)

    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "scanner-shaper.icc").write_bytes(profile("Synthetic scanner, gamma and matrix", SCANNER, GAMMA, targ))
    fitted, *_ = np.linalg.lstsq(encoded, xyz, rcond=None)
    (OUT / "scanner-matrix-only.icc").write_bytes(profile("Synthetic scanner, matrix only", fitted.T, None, targ))


if __name__ == "__main__":
    main()
