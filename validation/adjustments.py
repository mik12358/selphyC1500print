"""Reference for the photo adjustments (2.3): the same steps as Sources/SELPHYColorCore/selphy_adjust.c,
written directly on colours in double precision, without its tables. The tests compare the two."""
import numpy as np

D50 = np.array([0.96422, 1.0, 0.82521])
PROPHOTO = np.array([[0.7976749, 0.1351917, 0.0313534], [0.2880402, 0.7118741, 0.0000857], [0, 0, 0.8252100]])
BRADFORD = np.array([[0.8951, 0.2664, -0.1614], [-0.7502, 1.7135, 0.0367], [0.0389, -0.0685, 1.0296]])
D65_TO_D50 = np.array([[1.0479298, 0.0229468, -0.0501922], [0.0296278, 0.9904344, -0.0170738], [-0.0092430, 0.0150552, 0.7518743]])
OK_M1 = np.array([[0.8189330101, 0.3618667424, -0.1288597137], [0.0329845436, 0.9293118715, 0.0361456387],
                  [0.0482003018, 0.2643662691, 0.6338517070]])
OK_M2 = np.array([[0.2104542553, 0.7936177850, -0.0040720468], [1.9779984951, -2.4285922050, 0.4505937099],
                  [0.0259040371, 0.7827717662, -0.8086757660]])
GAMMA = 2.19921875
GRID = np.linspace(0, 1, 4097)
NAMES = ("exposure", "contrast", "highlights", "midtones", "shadows", "temperature", "tint", "vibrance")


def decode(rgb16):
    """Working-space RGB (uint16) -> XYZ D50, white at Y = 1."""
    return (np.asarray(rgb16) / 65535.0) ** GAMMA @ PROPHOTO.T


def lightness(y):
    y = np.maximum(y, 0)
    return np.where(y > 216 / 24389, 116 * np.cbrt(y) - 16, y * 24389 / 27)


def luminance(l):
    return np.where(l > 8, ((l + 16) / 116) ** 3, l * 27 / 24389)


def smooth(t):
    t = np.clip(t, 0, 1)
    return t * t * (3 - 2 * t)


def exposed(y, stops):
    g = 2.0 ** stops
    return y * g if stops <= 0 else y * g / np.cbrt(1 + (g ** 3 - 1) * y ** 3)


def _daylight(kelvin):
    t = kelvin
    if t <= 7000:
        x = -4.6070e9 / t ** 3 + 2.9678e6 / t ** 2 + 99.11 / t + 0.244063
    else:
        x = -2.0064e9 / t ** 3 + 1.9018e6 / t ** 2 + 247.48 / t + 0.23704
    y = -3 * x * x + 2.87 * x - 0.275
    return np.array([4 * x, 9 * y]) / (-2 * x + 12 * y + 3)


def adaptation(temperature, tint):
    uv = np.array([4 * D50[0], 9 * D50[1]]) / (D50[0] + 15 * D50[1] + 3 * D50[2])
    uv = uv + _daylight(1e6 / (1e6 / 5003 + temperature / 100 * 80)) - _daylight(5003.0)
    u, v = uv[0], uv[1] - tint / 100 * 0.013
    d = 6 * u - 16 * v + 12
    x, y = 9 * u / d, 4 * v / d
    white = np.array([x / y, 1, (1 - x - y) / y])
    return np.linalg.inv(BRADFORD) @ np.diag((BRADFORD @ white) / (BRADFORD @ D50)) @ BRADFORD


def _bias(t, amount):
    return t / (t + (1 - t) * np.exp(-amount))


def _inverse(y):
    return np.interp(GRID, y, GRID)


def _highlights(amount):
    u = np.clip((GRID - 0.35) / 0.65, 0, 1)
    y = GRID - abs(amount) * 6.75 * u * u * (1 - u)
    return _inverse(y) if amount > 0 else y


def tone_curve(contrast=0, highlights=0, midtones=0, shadows=0, pivot=0.5):
    """L*/100 after the four tone controls, at the points of GRID."""
    y = GRID
    if contrast:
        k = np.sqrt(abs(contrast) / 100 * 9)
        s = (np.tanh(k * (GRID - 0.5)) / np.tanh(k / 2) + 1) / 2
        if contrast < 0:
            s = _inverse(s)
        move = np.log((1 - pivot) / pivot)
        y = _bias(np.interp(_bias(GRID, move), GRID, s), -move)
    y = _bias(y, midtones / 100 * 0.40)
    y = np.interp(y, GRID, _highlights(highlights / 100 * 0.13))
    y = np.interp(y, GRID, 1 - _highlights(-shadows / 100 * 0.13)[::-1])
    q = np.log(np.maximum(np.diff(y) * 4096, 1e-6))
    m = np.abs(q)
    q = np.sign(q) * np.where(m > 0.9, 0.9 + 0.35 * np.tanh((m - 0.9) / 0.35), m)
    y = np.concatenate([[0], np.cumsum(np.exp(q))])
    return y / y[-1]


def vibrance(xyz, amount):
    to_lms = (OK_M1 @ np.linalg.inv(D65_TO_D50)).T
    lms = xyz @ to_lms
    ok = np.copysign(np.cbrt(np.maximum(np.abs(lms), 1e-9)), lms) @ OK_M2.T
    chroma = np.hypot(ok[:, 1], ok[:, 2])
    v = amount / 100
    if v < 0:
        k = np.full(len(ok), 1 + 0.5 * v)
    else:
        hue = np.degrees(np.arctan2(ok[:, 2], ok[:, 1]))
        k = 1 + v * 1.3 * np.exp(-(chroma / 0.10) ** 2) * (1 - 0.7 * np.exp(-(chroma / 0.025) ** 2)) \
            * (1 - 0.5 * smooth(1 - np.abs(hue - 58) / 35))
    ok[:, 1:] *= k[:, None]
    out = (ok @ np.linalg.inv(OK_M2).T) ** 3 @ np.linalg.inv(to_lms)
    wanted = np.maximum(xyz[:, 1], 0)
    out = out * np.clip(wanted / np.maximum(out[:, 1], 1e-9), 0.5, 2)[:, None]
    return out + (wanted - out[:, 1])[:, None] * D50


def adjust(rgb16, mean_lightness, exposure=0, contrast=0, highlights=0, midtones=0, shadows=0,
           temperature=0, tint=0, vibrance_amount=0):
    """Working-space RGB (uint16, N x 3) -> adjusted working-space RGB (float, 0...65535)."""
    xyz = decode(rgb16)
    if temperature or tint:
        keep = smooth((xyz[:, 1:2] - 0.5) / 0.5)
        xyz = (xyz @ adaptation(temperature, tint).T) * (1 - keep) + xyz * keep
    stops = exposure / 10
    y = np.maximum(xyz[:, 1], 1e-9)
    to = exposed(y, stops)
    if contrast or highlights or midtones or shadows:
        pivot = float(np.clip(lightness(exposed(luminance(np.float64(mean_lightness)), stops)), 35, 65)) / 100
        to = luminance(100 * np.interp(lightness(to) / 100, GRID, tone_curve(contrast, highlights, midtones, shadows, pivot)))
    xyz = xyz * (to / y)[:, None]
    if vibrance_amount:
        xyz = vibrance(xyz, vibrance_amount)
    rgb = xyz @ np.linalg.inv(PROPHOTO).T
    grey = np.clip(xyz[:, 1:2], 0, 1)
    high, low = rgb.max(axis=1, keepdims=True), rgb.min(axis=1, keepdims=True)
    below, above = np.minimum(low, 0), np.maximum(high, 1)
    with np.errstate(divide="ignore", invalid="ignore"):
        fits = np.where(low < 0, grey / (grey - below), 1.0)
    kept = np.maximum(fits, 0.25 + 0.75 * 0.02 / (0.02 - below / np.maximum(high, 1e-9)))
    kept = np.minimum(kept, (1 - grey + 0.25) / (above - grey + 0.25))
    out = grey + (rgb - grey) * kept
    out = out / np.maximum(out.max(axis=1, keepdims=True), 1)
    return np.clip(out, 0, 1) ** (1 / GAMMA) * 65535
