"""ctypes wrapper around the portable colour core (the same C code the app uses).

Set SELPHY_CORE_LIB to the shared library, or build it first:
    cmake -S . -B build && cmake --build build --target selphy_core_shared
"""
import ctypes
import os
from pathlib import Path

import numpy as np

INTENT_PERCEPTUAL, INTENT_RELATIVE, INTENT_SATURATION = 0, 1, 2
D50 = np.array([0.9642, 1.0, 0.8249])


def _find_library():
    env = os.environ.get("SELPHY_CORE_LIB")
    if env:
        return env
    root = Path(__file__).resolve().parent.parent
    for name in ("libselphy_core_shared.so", "libselphy_core_shared.dylib", "selphy_core_shared.dll"):
        for folder in ("build", "build-validation", "."):
            candidate = root / folder / name
            if candidate.exists():
                return str(candidate)
    raise FileNotFoundError(
        "Colour core library not found. Build it with: cmake -S . -B build && "
        "cmake --build build --target selphy_core_shared (or set SELPHY_CORE_LIB).")


class _Options(ctypes.Structure):
    _fields_ = [("intent", ctypes.c_int), ("black_point_compensation", ctypes.c_int), ("exact", ctypes.c_int)]


class _CheckArea(ctypes.Structure):
    _fields_ = [("x", ctypes.c_int), ("y", ctypes.c_int), ("size", ctypes.c_int),
                ("lab", ctypes.c_double * 3), ("spread", ctypes.c_double)]


class _Adjustments(ctypes.Structure):
    _fields_ = [(name, ctypes.c_int) for name in
                ("exposure", "contrast", "highlights", "midtones", "shadows", "temperature", "tint", "vibrance")]


_lib = None


def lib():
    global _lib
    if _lib is None:
        _lib = ctypes.CDLL(_find_library())
        u16 = np.ctypeslib.ndpointer(np.uint16, flags="C_CONTIGUOUS")
        f64 = np.ctypeslib.ndpointer(np.float64, flags="C_CONTIGUOUS")
        _lib.selphy_source_to_lab.argtypes = [ctypes.c_char_p, ctypes.c_size_t, u16, f64, ctypes.c_size_t]
        _lib.selphy_printer_predict_lab.argtypes = [ctypes.c_char_p, ctypes.c_size_t, ctypes.c_int, u16, f64, ctypes.c_size_t]
        _lib.selphy_printer_from_lab.argtypes = [ctypes.c_char_p, ctypes.c_size_t, f64, u16, ctypes.c_size_t]
        _lib.selphy_transform_create.argtypes = [
            ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t,
            ctypes.POINTER(_Options), ctypes.POINTER(ctypes.c_void_p)]
        _lib.selphy_transform_apply_rgb16.argtypes = [ctypes.c_void_p, u16, u16, ctypes.c_size_t]
        _lib.selphy_transform_free.argtypes = [ctypes.c_void_p]
        _lib.selphy_working_profile.argtypes = [ctypes.c_char_p, ctypes.POINTER(ctypes.c_size_t)]
        _lib.selphy_working_transform_create.argtypes = [ctypes.c_char_p, ctypes.c_size_t, ctypes.POINTER(ctypes.c_void_p)]
        _lib.selphy_working_mean_lightness.argtypes = [u16, ctypes.c_size_t]
        _lib.selphy_working_mean_lightness.restype = ctypes.c_double
        _lib.selphy_adjuster_create.argtypes = [ctypes.POINTER(_Adjustments), ctypes.c_double, ctypes.POINTER(ctypes.c_void_p)]
        _lib.selphy_adjuster_apply_rgb16.argtypes = [ctypes.c_void_p, u16, u16, ctypes.c_size_t]
        _lib.selphy_adjuster_free.argtypes = [ctypes.c_void_p]
        _lib.selphy_delta_e2000.argtypes = [ctypes.c_double * 3, ctypes.c_double * 3]
        _lib.selphy_delta_e2000.restype = ctypes.c_double
        _lib.selphy_homography4.argtypes = [f64, f64, f64]
        _lib.selphy_chart_find_marks.argtypes = [u16, ctypes.c_size_t, ctypes.c_size_t, ctypes.c_char_p,
                                                 ctypes.c_size_t, ctypes.c_double, f64]
        _lib.selphy_chart_sample.argtypes = [u16, ctypes.c_size_t, ctypes.c_size_t, f64, f64, ctypes.c_size_t,
                                             ctypes.c_double, ctypes.c_uint, u16]
        u8 = np.ctypeslib.ndpointer(np.uint8, flags="C_CONTIGUOUS")
        _lib.selphy_check_choose_areas.argtypes = [
            ctypes.c_char_p, ctypes.c_size_t, u8, ctypes.c_size_t, ctypes.c_size_t, ctypes.c_int, ctypes.c_int,
            ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.POINTER(_CheckArea), ctypes.POINTER(ctypes.c_int),
            ctypes.POINTER(_CheckArea)]
        _lib.selphy_check_align.argtypes = [u8, ctypes.c_size_t, ctypes.c_size_t, u16, ctypes.c_size_t,
                                            ctypes.c_size_t, ctypes.c_void_p, f64, ctypes.POINTER(ctypes.c_double)]
        _lib.selphy_status_message.restype = ctypes.c_char_p
        _lib.selphy_status_message.argtypes = [ctypes.c_int]
    return _lib


def _check(status):
    if status != 0:
        raise RuntimeError("colour core error: " + lib().selphy_status_message(status).decode())


def _rgb16(values):
    arr = np.ascontiguousarray(np.asarray(values, dtype=np.uint16).reshape(-1, 3))
    return arr


def source_to_lab(icc, rgb16):
    """RGB (uint16, N x 3) in the colour space of `icc` (bytes, None = sRGB) -> Lab D50, relative."""
    rgb = _rgb16(rgb16)
    out = np.zeros((len(rgb), 3), dtype=np.float64)
    _check(lib().selphy_source_to_lab(icc, len(icc) if icc else 0, rgb, out, len(rgb)))
    return out


def printer_predict_lab(printer_icc, rgb16, intent=INTENT_RELATIVE):
    """Device RGB sent to the printer -> predicted Lab through the profile's A2B table."""
    rgb = _rgb16(rgb16)
    out = np.zeros((len(rgb), 3), dtype=np.float64)
    _check(lib().selphy_printer_predict_lab(printer_icc, len(printer_icc), intent, rgb, out, len(rgb)))
    return out


def correct(printer_icc, rgb16, intent=INTENT_PERCEPTUAL, black_point_compensation=False, source_icc=None):
    """The app's correction: source RGB -> printer device RGB values (uint16)."""
    rgb = _rgb16(rgb16)
    handle = ctypes.c_void_p()
    options = _Options(intent, int(black_point_compensation), 0)
    _check(lib().selphy_transform_create(
        source_icc, len(source_icc) if source_icc else 0, printer_icc, len(printer_icc),
        ctypes.byref(options), ctypes.byref(handle)))
    try:
        out = np.zeros_like(rgb)
        lib().selphy_transform_apply_rgb16(handle, rgb, out, len(rgb))
        return out
    finally:
        lib().selphy_transform_free(handle)


def working_profile():
    """ICC bytes of the space the photo adjustments work in."""
    size = ctypes.c_size_t()
    _check(lib().selphy_working_profile(None, ctypes.byref(size)))
    out = ctypes.create_string_buffer(size.value)
    _check(lib().selphy_working_profile(out, ctypes.byref(size)))
    return out.raw


def to_working(rgb16, source_icc=None):
    """Source RGB (uint16) -> working space (uint16)."""
    rgb = _rgb16(rgb16)
    handle = ctypes.c_void_p()
    _check(lib().selphy_working_transform_create(source_icc, len(source_icc) if source_icc else 0, ctypes.byref(handle)))
    try:
        out = np.zeros_like(rgb)
        lib().selphy_transform_apply_rgb16(handle, rgb, out, len(rgb))
        return out
    finally:
        lib().selphy_transform_free(handle)


def mean_lightness(working_rgb16):
    rgb = _rgb16(working_rgb16)
    return lib().selphy_working_mean_lightness(rgb, len(rgb))


def adjust(working_rgb16, mean_l, **values):
    """The app's photo adjustments, from working space to working space."""
    rgb = _rgb16(working_rgb16)
    handle = ctypes.c_void_p()
    _check(lib().selphy_adjuster_create(ctypes.byref(_Adjustments(**values)), mean_l, ctypes.byref(handle)))
    try:
        out = np.zeros_like(rgb)
        lib().selphy_adjuster_apply_rgb16(handle, rgb, out, len(rgb))
        return out
    finally:
        lib().selphy_adjuster_free(handle)


def printer_from_lab(printer_icc, lab):
    """Lab D50 (relative to the paper white) -> device RGB (uint16) that prints it, relative colorimetric."""
    values = np.ascontiguousarray(np.asarray(lab, dtype=np.float64).reshape(-1, 3))
    out = np.zeros((len(values), 3), dtype=np.uint16)
    _check(lib().selphy_printer_from_lab(printer_icc, len(printer_icc), values, out, len(values)))
    return out


def delta_e2000(lab1, lab2):
    a = np.atleast_2d(np.asarray(lab1, dtype=np.float64))
    b = np.atleast_2d(np.asarray(lab2, dtype=np.float64))
    a, b = np.broadcast_arrays(a, b)
    f = lib().selphy_delta_e2000
    return np.array([f((ctypes.c_double * 3)(*x), (ctypes.c_double * 3)(*y)) for x, y in zip(a, b)])


def lab_to_xyz(lab):
    lab = np.asarray(lab, dtype=np.float64)
    fy = (lab[..., 0] + 16) / 116
    fx = fy + lab[..., 1] / 500
    fz = fy - lab[..., 2] / 200
    d = 6 / 29

    def inv(t):
        return np.where(t > d, t ** 3, 3 * d * d * (t - 4 / 29))
    return np.stack([inv(fx), inv(fy), inv(fz)], axis=-1) * D50


def xyz_to_lab(xyz):
    t = np.asarray(xyz, dtype=np.float64) / D50
    d = 6 / 29

    def f(v):
        return np.where(v > d ** 3, np.cbrt(v), v / (3 * d * d) + 4 / 29)
    fx, fy, fz = f(t[..., 0]), f(t[..., 1]), f(t[..., 2])
    return np.stack([116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz)], axis=-1)


def normalise_to_paper_white(lab, white_lab):
    """Re-express Lab relative to the paper white (media-relative), like the intended values."""
    xyz = lab_to_xyz(lab) / lab_to_xyz(np.asarray(white_lab)) * D50
    return xyz_to_lab(xyz)


# ---- The app's chart analysis (C core), for cross-checks against analyze_scan.py ----

class ChartError(RuntimeError):
    def __init__(self, status):
        super().__init__(lib().selphy_status_message(status).decode())
        self.status = status


def core_homography(src, dst):
    """3x3 matrix mapping 4 src points to 4 dst points (the core's solver)."""
    h = np.zeros(9, dtype=np.float64)
    _check(lib().selphy_homography4(np.ascontiguousarray(src, dtype=np.float64).reshape(8),
                                    np.ascontiguousarray(dst, dtype=np.float64).reshape(8), h))
    return h.reshape(3, 3)


def core_find_marks(rgb, icc, chart_aspect):
    """Corner mark centres (tl, tr, br, bl) found by the core in a full-resolution scan."""
    data = np.ascontiguousarray(rgb, dtype=np.uint16)
    out = np.zeros(8, dtype=np.float64)
    status = lib().selphy_chart_find_marks(data, data.shape[1], data.shape[0], icc, len(icc) if icc else 0,
                                           float(chart_aspect), out)
    if status != 0:
        raise ChartError(status)
    return out.reshape(4, 2)


def core_sample(rgb, h, rects, inner=0.6, n=14):
    """Per-rectangle median samples computed by the core (same lattice as analyze_scan.sample_rect)."""
    data = np.ascontiguousarray(rgb, dtype=np.uint16)
    r = np.ascontiguousarray(rects, dtype=np.float64).reshape(-1)
    out = np.zeros((len(r) // 4, 3), dtype=np.uint16)
    _check(lib().selphy_chart_sample(data, data.shape[1], data.shape[0],
                                     np.ascontiguousarray(h, dtype=np.float64).reshape(9), r, len(r) // 4,
                                     float(inner), int(n), out))
    return out


# ---- A printed sheet checked with the scanner (C core only: the app has no Python reference for it) ----

def check_areas(printer_icc, sheet, size=59, edge=48, most=16, white_size=30, white_edge=12):
    """Even areas of a sheet (uint8, H x W x 3) as dicts, and the area of bare paper (None without one)."""
    data = np.ascontiguousarray(sheet, dtype=np.uint8)
    areas, count, white = (_CheckArea * most)(), ctypes.c_int(), _CheckArea()
    _check(lib().selphy_check_choose_areas(
        printer_icc, len(printer_icc), data, data.shape[1], data.shape[0], size, edge, most, white_size, white_edge,
        areas, ctypes.byref(count), ctypes.byref(white)))

    def plain(a):
        return {"x": a.x, "y": a.y, "size": a.size, "lab": list(a.lab), "spread": a.spread}
    return [plain(a) for a in areas[:count.value]], plain(white) if white.size else None


def check_align(sheet, scan, corners=None):
    """(3x3 matrix from sheet to scan pixels, match 0...1) of a printed sheet found in its scan."""
    data = np.ascontiguousarray(sheet, dtype=np.uint8)
    pixels = np.ascontiguousarray(scan, dtype=np.uint16)
    h, match = np.zeros(9, dtype=np.float64), ctypes.c_double()
    start = None if corners is None else (ctypes.c_double * 8)(*np.asarray(corners, dtype=np.float64).reshape(-1))
    _check(lib().selphy_check_align(data, data.shape[1], data.shape[0], pixels, pixels.shape[1], pixels.shape[0],
                                    start, h, ctypes.byref(match)))
    return h.reshape(3, 3), match.value
