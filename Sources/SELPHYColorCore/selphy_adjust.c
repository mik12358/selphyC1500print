/*
 * Photo adjustments (2.3): exposure, contrast, highlights, midtones, shadows, temperature, tint and
 * vibrance, applied to the photo before the printer conversion. See the header for the working space
 * and Documentation/HOW_IT_WORKS.md for the reasons behind each step.
 *
 * Everything that depends only on the settings (matrices, tables) is computed once, in double
 * precision, when the adjuster is created; the pixels then need table look-ups, 3x3 matrices and,
 * for the vibrance alone, OKLab.
 */
#include "selphy_color_core.h"
#include "lcms2.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

/* Strength of a control at the end of its travel. */
#define CONTRAST_STRENGTH 9.0
#define MIDTONES_STRENGTH 0.40
#define HIGHLIGHTS_STRENGTH 0.13      /* largest change of L* / 100, reached at two thirds of the range */
#define SHADOWS_STRENGTH 0.13
#define RANGE_START 0.35              /* highlights act above this L* / 100, shadows below its mirror */
#define TEMPERATURE_MIRED 80.0
#define TINT_STRENGTH 0.013           /* distance from the daylight locus in v' */
#define VIBRANCE_STRENGTH 1.3
#define DESATURATION_STRENGTH 0.5     /* at -100 half of the chroma is left */
/* The slope of the tone curve is free up to e^0.9 and never passes e^1.25 (nor its inverse). */
#define SLOPE_FREE 0.90
#define SLOPE_LIMIT 1.25
/* The temperature fades from this luminance to white, so that white stays the paper. */
#define FADE_START 0.5
#define OKLAB_MAX_CHROMA 0.35
#define SKIN_HUE 58.0
#define SKIN_WIDTH 35.0
#define SKIN_PROTECTION 0.5
#define GREY_PROTECTION 0.7
/* Putting the luminance back multiplies a colour by at most this (at least by its inverse): dark saturated blues and
   colours that do not exist, as in a ProPhoto photo, have next to no luminance to go by. */
#define LUMINANCE_LIMIT 2.0f
/* Back into the working space from below black at least this share of a colour is kept, and nearly all of it when it is
   hardly outside; the little still outside is clipped. */
#define KEPT_OUTSIDE 0.25f
#define HARDLY_OUTSIDE 0.02f
/* From above white: the room added over a colour's luminance when it is moved towards grey. With none, a bright yellow or
   orange, almost white by its luminance, would lose all its colour within one step of the exposure. */
#define ROOM_ABOVE 0.25f

/* The working space: ProPhoto primaries, white D50, gamma 2.2 as ICC profiles write it (563/256). A
   linear one would push LittleCMS off its fast path. */
#define WORKING_GAMMA 2.19921875

enum { CURVE = 4096, GAIN = 4096, TABLE = 1024, BLOCK = 256 };

struct selphy_adjuster {
    float to_xyz[9], from_xyz[9];
    float decode[65536];
    uint16_t encode[65536];
    int has_white, has_vibrance;
    float white[9];                 /* chromatic adaptation of temperature and tint */
    float fade[TABLE + 2];          /* share of the unadapted colour, by luminance */
    float gain[GAIN + 2];           /* exposure and tone curve together, by the square root of the luminance */
    float xyz_to_lms[9], lms_to_ok[9], ok_to_lms[9], lms_to_xyz[9];
    float chroma[TABLE + 2];        /* change of the OKLab chroma, by chroma */
    float hue[TABLE + 2];           /* less of it near skin, by hue (diamond angle, a quarter per quadrant) */
};

/* ---- Small mathematics ---------------------------------------------------------------- */

static double clamp(double v, double low, double high) { return v < low ? low : v > high ? high : v; }

static double smooth(double t) {
    t = clamp(t, 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

static double lightness(double y) {
    return y > 216.0 / 24389.0 ? 116.0 * cbrt(y) - 16.0 : y * 24389.0 / 27.0;
}

static double luminance(double l) {
    return l > 8.0 ? pow((l + 16.0) / 116.0, 3.0) : l * 27.0 / 24389.0;
}

static void multiply(const double a[9], const double b[9], double out[9]) {
    double m[9];
    for (int r = 0; r < 3; r++)
        for (int c = 0; c < 3; c++)
            m[r * 3 + c] = a[r * 3] * b[c] + a[r * 3 + 1] * b[3 + c] + a[r * 3 + 2] * b[6 + c];
    memcpy(out, m, sizeof m);
}

static void apply3(const double m[9], const double v[3], double out[3]) {
    for (int r = 0; r < 3; r++) out[r] = m[r * 3] * v[0] + m[r * 3 + 1] * v[1] + m[r * 3 + 2] * v[2];
}

static void invert(const double m[9], double out[9]) {
    const double c0 = m[4] * m[8] - m[5] * m[7], c1 = m[5] * m[6] - m[3] * m[8], c2 = m[3] * m[7] - m[4] * m[6];
    const double d = 1.0 / (m[0] * c0 + m[1] * c1 + m[2] * c2);
    const double r[9] = {
        c0 * d, (m[2] * m[7] - m[1] * m[8]) * d, (m[1] * m[5] - m[2] * m[4]) * d,
        c1 * d, (m[0] * m[8] - m[2] * m[6]) * d, (m[2] * m[3] - m[0] * m[5]) * d,
        c2 * d, (m[1] * m[6] - m[0] * m[7]) * d, (m[0] * m[4] - m[1] * m[3]) * d};
    memcpy(out, r, sizeof r);
}

static void to_float(const double *from, float *to, int count) {
    for (int i = 0; i < count; i++) to[i] = (float)from[i];
}

static const double D50[3] = {0.96422, 1.0, 0.82521};
static const double PROPHOTO_TO_XYZ[9] = {
    0.7976749, 0.1351917, 0.0313534, 0.2880402, 0.7118741, 0.0000857, 0.0, 0.0, 0.8252100};
static const double BRADFORD[9] = {
    0.8951, 0.2664, -0.1614, -0.7502, 1.7135, 0.0367, 0.0389, -0.0685, 1.0296};
/* OKLab (Björn Ottosson, public domain), defined on XYZ D65, reached from D50 with Bradford. */
static const double D65_TO_D50[9] = {
    1.0479298, 0.0229468, -0.0501922, 0.0296278, 0.9904344, -0.0170738, -0.0092430, 0.0150552, 0.7518743};
static const double OK_M1[9] = {
    0.8189330101, 0.3618667424, -0.1288597137, 0.0329845436, 0.9293118715, 0.0361456387,
    0.0482003018, 0.2643662691, 0.6338517070};
static const double OK_M2[9] = {
    0.2104542553, 0.7936177850, -0.0040720468, 1.9779984951, -2.4285922050, 0.4505937099,
    0.0259040371, 0.7827717662, -0.8086757660};

/* ---- Temperature and tint --------------------------------------------------------------- */

/* CIE daylight locus, in u'v'. */
static void daylight_locus(double kelvin, double *u, double *v) {
    const double t = kelvin;
    const double x = t <= 7000.0
        ? -4.6070e9 / (t * t * t) + 2.9678e6 / (t * t) + 99.11 / t + 0.244063
        : -2.0064e9 / (t * t * t) + 1.9018e6 / (t * t) + 247.48 / t + 0.23704;
    const double y = -3.0 * x * x + 2.87 * x - 0.275;
    const double d = -2.0 * x + 12.0 * y + 3.0;
    *u = 4.0 * x / d;
    *v = 9.0 * y / d;
}

/* The white of the adjusted photo: D50 moved along the daylight locus (warmer: positive), and across it. */
static void adapted_white(double mired, double tint, double white[3]) {
    double u, v, u0, v0;
    daylight_locus(5003.0, &u0, &v0);
    daylight_locus(1e6 / (1e6 / 5003.0 + mired), &u, &v);
    const double d = D50[0] + 15.0 * D50[1] + 3.0 * D50[2];
    u += 4.0 * D50[0] / d - u0;
    v += 9.0 * D50[1] / d - v0 - tint;
    const double e = 6.0 * u - 16.0 * v + 12.0;
    const double x = 9.0 * u / e, y = 4.0 * v / e;
    white[0] = x / y;
    white[1] = 1.0;
    white[2] = (1.0 - x - y) / y;
}

static void adaptation(double mired, double tint, double out[9]) {
    double white[3], from[3], to[3], inverse[9];
    adapted_white(mired, tint, white);
    apply3(BRADFORD, D50, from);
    apply3(BRADFORD, white, to);
    const double scale[9] = {to[0] / from[0], 0, 0, 0, to[1] / from[1], 0, 0, 0, to[2] / from[2]};
    invert(BRADFORD, inverse);
    multiply(scale, BRADFORD, out);
    multiply(inverse, out, out);
}

/* ---- Exposure and tone curve ------------------------------------------------------------- */

/* A real change of exposure; brightening rolls off towards white instead of clipping, and leaves white alone. */
static double exposed(double y, double stops) {
    const double g = exp2(stops);
    return stops <= 0.0 ? y * g : y * g / cbrt(1.0 + (g * g * g - 1.0) * y * y * y);
}

/* The curves below map L* / 100 (0...1) to itself, on CURVE + 1 points; 0 and 1 stay. */

static double curve_at(const double *y, double x) {
    const double p = clamp(x, 0.0, 1.0) * CURVE;
    int i = (int)p;
    if (i >= CURVE) i = CURVE - 1;
    return y[i] + (p - i) * (y[i + 1] - y[i]);
}

/* The inverse of an increasing curve. */
static void curve_invert(double *y) {
    double inverse[CURVE + 1];
    int j = 0;
    for (int i = 0; i <= CURVE; i++) {
        const double x = (double)i / CURVE;
        while (j < CURVE - 1 && y[j + 1] < x) j++;
        const double width = y[j + 1] - y[j];
        inverse[i] = clamp((j + (width > 0.0 ? (x - y[j]) / width : 0.0)) / CURVE, 0.0, 1.0);
    }
    memcpy(y, inverse, sizeof inverse);
}

static double bias(double t, double amount) {
    const double d = t + (1.0 - t) * exp(-amount);
    return d > 0.0 ? t / d : 0.0;
}

/* An S around `pivot`; negative: its inverse. */
static void curve_contrast(double *y, double amount, double pivot) {
    double s[CURVE + 1];
    const double k = sqrt(fabs(amount)), move = log((1.0 - pivot) / pivot);
    for (int i = 0; i <= CURVE; i++) s[i] = (tanh(k * ((double)i / CURVE - 0.5)) / tanh(k / 2.0) + 1.0) / 2.0;
    if (amount < 0.0) curve_invert(s);
    /* The pivot is moved to the middle, where the S has its centre, and back. */
    for (int i = 0; i <= CURVE; i++) y[i] = bias(curve_at(s, bias((double)i / CURVE, move)), -move);
}

/* Highlights: negative darkens them, positive (the inverse) brightens them; both ends stay. */
static double darkened_highlights(double t, double amount) {
    const double u = clamp((t - RANGE_START) / (1.0 - RANGE_START), 0.0, 1.0);
    return t - amount * 6.75 * u * u * (1.0 - u);
}

static void curve_highlights(double *y, double amount) {
    for (int i = 0; i <= CURVE; i++) y[i] = darkened_highlights((double)i / CURVE, fabs(amount));
    if (amount > 0.0) curve_invert(y);
}

/* The mirror of the highlights. */
static void curve_shadows(double *y, double amount) {
    double m[CURVE + 1];
    curve_highlights(m, -amount);
    for (int i = 0; i <= CURVE; i++) y[i] = 1.0 - m[CURVE - i];
}

static void compose(const double *then, double *curve) {
    for (int i = 0; i <= CURVE; i++) curve[i] = curve_at(then, curve[i]);
}

/* Several controls pushed together would make parts of the curve almost vertical (noise, banding) or flat
   (tones merged): the logarithm of the slope bends towards a limit, and the ends are brought back to 0 and 1. */
static void limit_slope(double *y) {
    double limited[CURVE + 1];
    limited[0] = 0.0;
    for (int i = 0; i < CURVE; i++) {
        const double q = log(fmax((y[i + 1] - y[i]) * CURVE, 1e-6));
        double m = fabs(q);
        if (m > SLOPE_FREE) m = SLOPE_FREE + (SLOPE_LIMIT - SLOPE_FREE) * tanh((m - SLOPE_FREE) / (SLOPE_LIMIT - SLOPE_FREE));
        limited[i + 1] = limited[i] + exp(q < 0.0 ? -m : m);
    }
    for (int i = 0; i <= CURVE; i++) y[i] = limited[i] / limited[CURVE];
}

static void tone_curve(const selphy_adjustments *a, double pivot, double *curve) {
    double step[CURVE + 1];
    for (int i = 0; i <= CURVE; i++) curve[i] = (double)i / CURVE;
    if (a->contrast != 0) curve_contrast(curve, a->contrast / 100.0 * CONTRAST_STRENGTH, pivot);
    if (a->midtones != 0)
        for (int i = 0; i <= CURVE; i++) curve[i] = bias(curve[i], a->midtones / 100.0 * MIDTONES_STRENGTH);
    if (a->highlights != 0) {
        curve_highlights(step, a->highlights / 100.0 * HIGHLIGHTS_STRENGTH);
        compose(step, curve);
    }
    if (a->shadows != 0) {
        curve_shadows(step, a->shadows / 100.0 * SHADOWS_STRENGTH);
        compose(step, curve);
    }
    limit_slope(curve);
}

/* ---- Working space ------------------------------------------------------------------------ */

static cmsHPROFILE working_profile(cmsContext ctx) {
    static const cmsCIExyY white = {0.3457029, 0.3585386, 1.0};
    static const cmsCIExyYTRIPLE primaries = {{0.7347, 0.2653, 1.0}, {0.1596, 0.8404, 1.0}, {0.0366, 0.0001, 1.0}};
    cmsToneCurve *gamma = cmsBuildGamma(ctx, WORKING_GAMMA);
    if (gamma == NULL) return NULL;
    cmsToneCurve *curves[3] = {gamma, gamma, gamma};
    cmsHPROFILE profile = cmsCreateRGBProfileTHR(ctx, &white, &primaries, curves);
    cmsFreeToneCurve(gamma);
    return profile;
}

selphy_status selphy_working_profile(uint8_t *icc, size_t *size) {
    if (size == NULL) return SELPHY_ERR_ARGUMENT;
    cmsContext ctx = cmsCreateContext(NULL, NULL);
    if (ctx == NULL) return SELPHY_ERR_MEMORY;
    cmsHPROFILE profile = working_profile(ctx);
    cmsUInt32Number needed = 0;
    selphy_status status = SELPHY_OK;
    if (profile == NULL || !cmsSaveProfileToMem(profile, NULL, &needed)) {
        status = SELPHY_ERR_MEMORY;
    } else if (icc != NULL && *size < needed) {
        status = SELPHY_ERR_ARGUMENT;
    } else if (icc != NULL) {
        if (cmsSaveProfileToMem(profile, icc, &needed)) {
            /* A fixed creation date (2026-12-31), so that the same bytes come out every time. */
            static const uint8_t date[12] = {0x07, 0xEA, 0, 12, 0, 31, 0, 0, 0, 0, 0, 0};
            memcpy(icc + 24, date, sizeof date);
        } else {
            status = SELPHY_ERR_MEMORY;
        }
    }
    *size = needed;
    if (profile != NULL) cmsCloseProfile(profile);
    cmsDeleteContext(ctx);
    return status;
}

/* ---- Adjuster ------------------------------------------------------------------------------ */

static int in_range(int value, int limit) { return value >= -limit && value <= limit; }

static int adjustments_are_valid(const selphy_adjustments *a) {
    return in_range(a->exposure, SELPHY_ADJUST_EXPOSURE_MAX) && in_range(a->contrast, SELPHY_ADJUST_MAX)
        && in_range(a->highlights, SELPHY_ADJUST_MAX) && in_range(a->midtones, SELPHY_ADJUST_MAX)
        && in_range(a->shadows, SELPHY_ADJUST_MAX) && in_range(a->temperature, SELPHY_ADJUST_MAX)
        && in_range(a->tint, SELPHY_ADJUST_MAX) && in_range(a->vibrance, SELPHY_ADJUST_MAX);
}

static void fill_tone(selphy_adjuster *p, const selphy_adjustments *a, double mean_lightness) {
    const double stops = a->exposure / 10.0;
    const int has_curve = a->contrast != 0 || a->highlights != 0 || a->midtones != 0 || a->shadows != 0;
    double curve[CURVE + 1];
    /* The contrast turns around the photo's own mean lightness, as the exposure leaves it. */
    const double pivot = clamp(lightness(exposed(luminance(clamp(mean_lightness, 0.0, 100.0)), stops)), 35.0, 65.0) / 100.0;
    if (has_curve) tone_curve(a, pivot, curve);
    for (int i = 0; i < GAIN + 2; i++) {
        const double root = i == 0 ? 0.0 : (double)i / GAIN;
        const double y = i == 0 ? 1e-9 : root * root;
        double to = exposed(y, stops);
        if (has_curve) to = luminance(100.0 * curve_at(curve, lightness(to) / 100.0));
        p->gain[i] = (float)(to / y);
    }
}

static void fill_vibrance(selphy_adjuster *p, int vibrance) {
    const double v = vibrance / 100.0;
    for (int i = 0; i < TABLE + 2; i++) {
        const double x = (double)i / TABLE, c = x * OKLAB_MAX_CHROMA;
        /* More for dull colours than for vivid ones, and little for almost grey ones (a cast would grow). */
        p->chroma[i] = (float)(v < 0.0 ? v * DESATURATION_STRENGTH
            : v * VIBRANCE_STRENGTH * exp(-pow(c / 0.10, 2.0)) * (1.0 - GREY_PROTECTION * exp(-pow(c / 0.025, 2.0))));
        const double t = 4.0 * x;
        const double a = t <= 1.0 ? 1.0 - t : t <= 3.0 ? 1.0 - t : t - 3.0;
        const double b = t <= 1.0 ? t : t <= 3.0 ? 2.0 - t : t - 4.0;
        const double degrees = atan2(b, a) * 180.0 / 3.14159265358979323846;
        p->hue[i] = (float)(v < 0.0 ? 1.0 : 1.0 - SKIN_PROTECTION * smooth(1.0 - fabs(degrees - SKIN_HUE) / SKIN_WIDTH));
    }
}

selphy_status selphy_adjuster_create(const selphy_adjustments *adjustments, double mean_lightness, selphy_adjuster **out) {
    if (out == NULL) return SELPHY_ERR_ARGUMENT;
    *out = NULL;
    if (adjustments == NULL || !adjustments_are_valid(adjustments) || !isfinite(mean_lightness)) return SELPHY_ERR_ARGUMENT;
    selphy_adjuster *p = (selphy_adjuster *)calloc(1, sizeof *p);
    if (p == NULL) return SELPHY_ERR_MEMORY;

    double m[9], inverse[9];
    to_float(PROPHOTO_TO_XYZ, p->to_xyz, 9);
    invert(PROPHOTO_TO_XYZ, inverse);
    to_float(inverse, p->from_xyz, 9);
    for (int i = 0; i < 65536; i++) {
        p->decode[i] = (float)pow(i / 65535.0, WORKING_GAMMA);
        p->encode[i] = (uint16_t)lround(pow(i / 65535.0, 1.0 / WORKING_GAMMA) * 65535.0);
    }
    p->has_white = adjustments->temperature != 0 || adjustments->tint != 0;
    if (p->has_white) {
        adaptation(adjustments->temperature / 100.0 * TEMPERATURE_MIRED, adjustments->tint / 100.0 * TINT_STRENGTH, m);
        to_float(m, p->white, 9);
        for (int i = 0; i < TABLE + 2; i++) p->fade[i] = (float)smooth(((double)i / TABLE - FADE_START) / (1.0 - FADE_START));
    }
    fill_tone(p, adjustments, mean_lightness);
    p->has_vibrance = adjustments->vibrance != 0;
    if (p->has_vibrance) {
        invert(D65_TO_D50, inverse);
        multiply(OK_M1, inverse, m);
        to_float(m, p->xyz_to_lms, 9);
        to_float(OK_M2, p->lms_to_ok, 9);
        invert(OK_M2, inverse);
        to_float(inverse, p->ok_to_lms, 9);
        invert(OK_M1, inverse);
        multiply(D65_TO_D50, inverse, m);
        to_float(m, p->lms_to_xyz, 9);
        fill_vibrance(p, adjustments->vibrance);
    }
    *out = p;
    return SELPHY_OK;
}

void selphy_adjuster_free(selphy_adjuster *adjuster) { free(adjuster); }

/* ---- Pixels --------------------------------------------------------------------------------- */

static inline float unit(float v) { return v < 0.0f ? 0.0f : v > 1.0f ? 1.0f : v; }

static inline float row(const float *m, int r, float a, float b, float c) {
    return m[3 * r] * a + m[3 * r + 1] * b + m[3 * r + 2] * c;
}

/* Linear interpolation; x within 0...1. */
static inline float look(const float *table, int steps, float x) {
    const float p = x * (float)steps;
    int i = (int)p;
    if (i >= steps) i = steps - 1;
    return table[i] + (p - (float)i) * (table[i + 1] - table[i]);
}

/* Cube root of a positive number: a first guess from its exponent, then two Newton steps. */
static inline float cube_root(float x) {
    uint32_t bits;
    memcpy(&bits, &x, sizeof bits);
    bits = bits / 3 + 709921077u;
    float y;
    memcpy(&y, &bits, sizeof y);
    y -= (y * y * y - x) / (3.0f * y * y);
    y -= (y * y * y - x) / (3.0f * y * y);
    return y;
}

/* The same for any number, with its sign. */
static inline float signed_cube_root(float x) { return copysignf(cube_root(fmaxf(fabsf(x), 1e-9f)), x); }

/* The vibrance of one block, in separate loops that the compiler can vectorise. The luminance is put back
   afterwards: OKLab keeps its own lightness, not Y, and tones could otherwise change places. */
static void vibrance_block(const selphy_adjuster *p, float *restrict X, float *restrict Y, float *restrict Z, int n) {
    float l[BLOCK], m[BLOCK], s[BLOCK], L[BLOCK], a[BLOCK], b[BLOCK], chroma[BLOCK], hue[BLOCK], scale[BLOCK];
    for (int i = 0; i < n; i++) {
        l[i] = signed_cube_root(row(p->xyz_to_lms, 0, X[i], Y[i], Z[i]));
        m[i] = signed_cube_root(row(p->xyz_to_lms, 1, X[i], Y[i], Z[i]));
        s[i] = signed_cube_root(row(p->xyz_to_lms, 2, X[i], Y[i], Z[i]));
    }
    for (int i = 0; i < n; i++) {
        L[i] = row(p->lms_to_ok, 0, l[i], m[i], s[i]);
        a[i] = row(p->lms_to_ok, 1, l[i], m[i], s[i]);
        b[i] = row(p->lms_to_ok, 2, l[i], m[i], s[i]);
        chroma[i] = fminf(sqrtf(a[i] * a[i] + b[i] * b[i]) / (float)OKLAB_MAX_CHROMA, 1.0f);
        const float f = b[i] / (fabsf(a[i]) + fabsf(b[i]) + 1e-12f);
        hue[i] = (a[i] < 0.0f ? 2.0f - f : b[i] < 0.0f ? 4.0f + f : f) * 0.25f;
    }
    for (int i = 0; i < n; i++) scale[i] = 1.0f + look(p->chroma, TABLE, chroma[i]) * look(p->hue, TABLE, hue[i]);
    for (int i = 0; i < n; i++) {
        const float A = a[i] * scale[i], B = b[i] * scale[i];
        float t = row(p->ok_to_lms, 0, L[i], A, B), u = row(p->ok_to_lms, 1, L[i], A, B), v = row(p->ok_to_lms, 2, L[i], A, B);
        t *= t * t;
        u *= u * u;
        v *= v * v;
        const float y = row(p->lms_to_xyz, 1, t, u, v);
        const float wanted = fmaxf(Y[i], 0.0f);
        const float back = fminf(fmaxf(wanted / fmaxf(y, 1e-9f), 1.0f / LUMINANCE_LIMIT), LUMINANCE_LIMIT);
        const float missing = wanted - y * back;   /* 0 but for those colours: put back as grey */
        X[i] = row(p->lms_to_xyz, 0, t, u, v) * back + missing * (float)D50[0];
        Y[i] = wanted;
        Z[i] = row(p->lms_to_xyz, 2, t, u, v) * back + missing * (float)D50[2];
    }
}

void selphy_adjuster_apply_rgb16(const selphy_adjuster *p, const uint16_t *input, uint16_t *output, size_t pixel_count) {
    if (p == NULL || input == NULL || output == NULL) return;
    float X[BLOCK], Y[BLOCK], Z[BLOCK];
    for (size_t start = 0; start < pixel_count; start += BLOCK) {
        const int n = pixel_count - start < BLOCK ? (int)(pixel_count - start) : BLOCK;
        const uint16_t *in = input + 3 * start;
        uint16_t *out = output + 3 * start;
        for (int i = 0; i < n; i++) {
            const float r = p->decode[in[3 * i]], g = p->decode[in[3 * i + 1]], b = p->decode[in[3 * i + 2]];
            float x = row(p->to_xyz, 0, r, g, b), y = row(p->to_xyz, 1, r, g, b), z = row(p->to_xyz, 2, r, g, b);
            if (p->has_white) {
                const float keep = look(p->fade, TABLE, unit(y));
                const float wx = row(p->white, 0, x, y, z), wy = row(p->white, 1, x, y, z), wz = row(p->white, 2, x, y, z);
                x = wx + (x - wx) * keep;
                y = wy + (y - wy) * keep;
                z = wz + (z - wz) * keep;
            }
            const float k = look(p->gain, GAIN, sqrtf(unit(y)));
            X[i] = x * k;
            Y[i] = y * k;
            Z[i] = z * k;
        }
        if (p->has_vibrance) vibrance_block(p, X, Y, Z, n);
        for (int i = 0; i < n; i++) {
            /* A colour out of the working space is moved towards the grey of its luminance until it fits:
               its lightness and hue stay, where clipping the channels would change both. The purest colours, almost
               black or white by their luminance, would lose everything: some of it is kept, and what is still above
               white is made darker as a whole, so that the hue stays (see KEPT_OUTSIDE and ROOM_ABOVE). */
            const float y = unit(Y[i]);
            float c[3] = {row(p->from_xyz, 0, X[i], Y[i], Z[i]), row(p->from_xyz, 1, X[i], Y[i], Z[i]),
                          row(p->from_xyz, 2, X[i], Y[i], Z[i])};
            const float high = fmaxf(c[0], fmaxf(c[1], c[2])), low = fminf(c[0], fminf(c[1], c[2]));
            if (low < 0.0f || high > 1.0f) {
                float t = 1.0f;
                if (low < 0.0f)
                    t = fmaxf(y / (y - low), KEPT_OUTSIDE + (1.0f - KEPT_OUTSIDE) * HARDLY_OUTSIDE / (HARDLY_OUTSIDE - low / fmaxf(high, 1e-9f)));
                if (high > 1.0f) t = fminf(t, (1.0f - y + ROOM_ABOVE) / (high - y + ROOM_ABOVE));
                const float scale = 1.0f / fmaxf(y + (high - y) * t, 1.0f);
                for (int j = 0; j < 3; j++) c[j] = (y + (c[j] - y) * t) * scale;
            }
            for (int j = 0; j < 3; j++) out[3 * i + j] = p->encode[(int)(unit(c[j]) * 65535.0f + 0.5f)];
        }
    }
}

double selphy_working_mean_lightness(const uint16_t *working_rgb16, size_t pixel_count) {
    if (working_rgb16 == NULL || pixel_count == 0) return 50.0;
    double sum = 0.0;
    for (size_t i = 0; i < pixel_count; i++) {
        const uint16_t *c = working_rgb16 + 3 * i;
        double y = 0.0;
        for (int j = 0; j < 3; j++) y += PROPHOTO_TO_XYZ[3 + j] * pow(c[j] / 65535.0, WORKING_GAMMA);
        sum += lightness(y);
    }
    return sum / (double)pixel_count;
}
