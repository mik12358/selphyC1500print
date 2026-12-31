/*
 * Tests for the portable colour core (Sources/SELPHYColorCore).
 * Run via CMake/ctest on Linux or macOS; argv[1] = path to the Farbenwerk CP1500 profile.
 *
 * Tolerances are stated in CIEDE2000 and justified where they are defined.
 */
#include "selphy_color_core.h"
#include "lcms2.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures = 0;
static int checks = 0;

#define CHECK(cond, ...)                                              \
    do {                                                              \
        checks++;                                                     \
        if (!(cond)) {                                                \
            failures++;                                               \
            printf("FAIL %s:%d: ", __FILE__, __LINE__);               \
            printf(__VA_ARGS__);                                      \
            printf("\n");                                             \
        }                                                             \
    } while (0)

static uint8_t *read_file(const char *path, size_t *size) {
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *buffer = (uint8_t *)malloc((size_t)n);
    if (!buffer || fread(buffer, 1, (size_t)n, f) != (size_t)n) { fclose(f); free(buffer); return NULL; }
    fclose(f);
    *size = (size_t)n;
    return buffer;
}

/* 32-patch sRGB chart (same colours as the macOS integration chart). */
#define CHART_COUNT 32
static const double chart[CHART_COUNT][3] = {
    {0, 0, 0}, {.1, .1, .1}, {.25, .25, .25}, {.5, .5, .5}, {.75, .75, .75}, {.9, .9, .9}, {1, 1, 1}, {.95, .95, .9},
    {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {1, 1, 0}, {0, 1, 1}, {1, 0, 1}, {.85, .2, .1}, {.1, .25, .85},
    {.76, .52, .38}, {.65, .4, .3}, {.9, .65, .5}, {.35, .2, .15}, {.1, .35, .15}, {.25, .55, .3}, {.45, .65, .4}, {.75, .85, .65},
    {.1, .2, .35}, {.25, .4, .6}, {.45, .6, .8}, {.7, .8, .95}, {.2, .1, .25}, {.45, .2, .5}, {.7, .4, .75}, {.9, .7, .85}};
/* Patches the printer can reproduce: neutral steps (L* >= 27) and skin tones. */
static const int neutral_patches[] = {2, 3, 4, 5, 6, 7};
static const int skin_patches[] = {16, 17, 18};

static void make_chart16(uint16_t *rgb) {
    for (int i = 0; i < CHART_COUNT; i++)
        for (int c = 0; c < 3; c++)
            rgb[i * 3 + c] = (uint16_t)((int)lround(chart[i][c] * 255.0) * 257);
}

static const char *intent_name(int intent) {
    return intent == 0 ? "perceptual" : intent == 1 ? "relative" : "saturation";
}

static selphy_transform *make(const uint8_t *src, size_t src_n, const uint8_t *prn, size_t prn_n,
                              int intent, int bpc, int exact) {
    selphy_options options = {(selphy_intent)intent, bpc, exact};
    selphy_transform *t = NULL;
    selphy_status s = selphy_transform_create(src, src_n, prn, prn_n, &options, &t);
    CHECK(s == SELPHY_OK && t != NULL, "create(%s,bpc=%d,exact=%d): %s", intent_name(intent), bpc, exact, selphy_status_message(s));
    return t;
}

static void test_error_paths(const uint8_t *prn, size_t prn_n) {
    selphy_options options = {SELPHY_INTENT_PERCEPTUAL, 0, 0};
    selphy_transform *t = NULL;

    CHECK(selphy_transform_create(NULL, 0, prn, prn_n, NULL, &t) == SELPHY_ERR_ARGUMENT, "NULL options");
    CHECK(selphy_transform_create(NULL, 0, prn, prn_n, &options, NULL) == SELPHY_ERR_ARGUMENT, "NULL out");
    CHECK(selphy_transform_create(NULL, 0, NULL, 0, &options, &t) == SELPHY_ERR_ARGUMENT, "NULL printer");
    CHECK(t == NULL, "no transform on error");

    selphy_options bad = {(selphy_intent)7, 0, 0};
    CHECK(selphy_transform_create(NULL, 0, prn, prn_n, &bad, &t) == SELPHY_ERR_ARGUMENT, "invalid intent");

    const uint8_t garbage[64] = {1, 2, 3};
    CHECK(selphy_transform_create(NULL, 0, garbage, sizeof garbage, &options, &t) == SELPHY_ERR_PRINTER_PROFILE, "garbage printer");
    CHECK(selphy_transform_create(garbage, sizeof garbage, prn, prn_n, &options, &t) == SELPHY_ERR_SOURCE_PROFILE, "garbage source");
    CHECK(selphy_transform_create(garbage, 0, prn, prn_n, &options, &t) == SELPHY_ERR_ARGUMENT, "non-NULL source with size 0");

    /* Truncated real profile must be rejected, not crash. */
    CHECK(selphy_transform_create(NULL, 0, prn, prn_n / 2, &options, &t) == SELPHY_ERR_PRINTER_PROFILE, "truncated printer (half)");
    CHECK(selphy_transform_create(NULL, 0, prn, prn_n - 1, &options, &t) == SELPHY_ERR_PRINTER_PROFILE, "truncated printer (one byte)");
    CHECK(t == NULL, "no transform for truncated profile");

    /* A display-class sRGB profile is not a printer profile. */
    cmsHPROFILE srgb = cmsCreate_sRGBProfile();
    cmsUInt32Number size = 0;
    cmsSaveProfileToMem(srgb, NULL, &size);
    uint8_t *srgb_bytes = (uint8_t *)malloc(size);
    cmsSaveProfileToMem(srgb, srgb_bytes, &size);
    cmsCloseProfile(srgb);
    CHECK(selphy_transform_create(NULL, 0, srgb_bytes, size, &options, &t) == SELPHY_ERR_PRINTER_UNSUPPORTED, "sRGB as printer");

    /* A gray profile is not a valid RGB source. */
    cmsToneCurve *gamma = cmsBuildGamma(NULL, 2.2);
    cmsHPROFILE gray = cmsCreateGrayProfile(cmsD50_xyY(), gamma);
    cmsFreeToneCurve(gamma);
    cmsUInt32Number gray_size = 0;
    cmsSaveProfileToMem(gray, NULL, &gray_size);
    uint8_t *gray_bytes = (uint8_t *)malloc(gray_size);
    cmsSaveProfileToMem(gray, gray_bytes, &gray_size);
    cmsCloseProfile(gray);
    CHECK(selphy_transform_create(gray_bytes, gray_size, prn, prn_n, &options, &t) == SELPHY_ERR_SOURCE_UNSUPPORTED, "gray source");

    /* Explicit sRGB bytes must behave exactly like the built-in default. */
    uint16_t in[CHART_COUNT * 3], a[CHART_COUNT * 3], b[CHART_COUNT * 3];
    make_chart16(in);
    selphy_transform *builtin = make(NULL, 0, prn, prn_n, 1, 0, 0);
    srgb = cmsCreate_sRGBProfile();
    size = 0;
    cmsSaveProfileToMem(srgb, NULL, &size);
    free(srgb_bytes);
    srgb_bytes = (uint8_t *)malloc(size);
    cmsSaveProfileToMem(srgb, srgb_bytes, &size);
    cmsCloseProfile(srgb);
    selphy_transform *explicit_t = make(srgb_bytes, size, prn, prn_n, 1, 0, 0);
    if (builtin && explicit_t) {
        selphy_transform_apply_rgb16(builtin, in, a, CHART_COUNT);
        selphy_transform_apply_rgb16(explicit_t, in, b, CHART_COUNT);
        /* Saving/reloading quantises the matrix and white point (s15Fixed16): measured
           worst case 10/65535 over a 28^3 colour grid; allow 16 (0.025 %). */
        int max_diff = 0;
        for (size_t i = 0; i < sizeof a / sizeof *a; i++) {
            int d = abs((int)a[i] - (int)b[i]);
            if (d > max_diff) max_diff = d;
        }
        CHECK(max_diff <= 16, "explicit sRGB bytes vs built-in sRGB differ by %d/65535", max_diff);
    }
    selphy_transform_free(builtin);
    selphy_transform_free(explicit_t);
    free(srgb_bytes);
    free(gray_bytes);
}

static void test_effective_bpc(const uint8_t *prn, size_t prn_n) {
    uint16_t in[CHART_COUNT * 3], out0[CHART_COUNT * 3], out1[CHART_COUNT * 3];
    make_chart16(in);
    for (int intent = 0; intent < 3; intent++) {
        selphy_transform *off = make(NULL, 0, prn, prn_n, intent, 0, 0);
        selphy_transform *on = make(NULL, 0, prn, prn_n, intent, 1, 0);
        if (!off || !on) { selphy_transform_free(off); selphy_transform_free(on); continue; }
        selphy_transform_apply_rgb16(off, in, out0, CHART_COUNT);
        selphy_transform_apply_rgb16(on, in, out1, CHART_COUNT);
        int same = memcmp(out0, out1, sizeof out0) == 0;
        if (intent == SELPHY_INTENT_RELATIVE_COLORIMETRIC) {
            CHECK(selphy_transform_effective_bpc(off) == 0, "relative: BPC off stays off");
            CHECK(selphy_transform_effective_bpc(on) == 1, "relative: BPC on is on");
            CHECK(!same, "relative: BPC on must change the output");
        } else {
            /* ICC v4 printer profile: BPC is mandatory for perceptual and saturation. */
            CHECK(selphy_transform_effective_bpc(off) == 1, "%s: BPC forced on for v4 profile", intent_name(intent));
            CHECK(selphy_transform_effective_bpc(on) == 1, "%s: BPC on", intent_name(intent));
            CHECK(same, "%s: requested BPC must not change output when forced", intent_name(intent));
        }
        selphy_transform_free(off);
        selphy_transform_free(on);
    }
}

static int cmp_double(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return x < y ? -1 : x > y;
}

/* The optimised (precalculated) transform must agree with the exact pipeline.
   1 dE00 is about the just-noticeable difference; the optimisation error must be
   well below it, so mean <= 0.1 and max <= 0.5. */
/* The three intents use different printer tables, so a chart containing saturated
   colours must not convert identically. */
static void test_intents_are_distinct(const uint8_t *prn, size_t prn_n) {
    uint16_t in[CHART_COUNT * 3], out[3][CHART_COUNT * 3];
    make_chart16(in);
    for (int intent = 0; intent < 3; intent++) {
        selphy_transform *t = make(NULL, 0, prn, prn_n, intent, 0, 0);
        if (!t) return;
        selphy_transform_apply_rgb16(t, in, out[intent], CHART_COUNT);
        selphy_transform_free(t);
    }
    CHECK(memcmp(out[0], out[1], sizeof out[0]) != 0, "perceptual and relative output identical");
    CHECK(memcmp(out[0], out[2], sizeof out[0]) != 0, "perceptual and saturation output identical");
    CHECK(memcmp(out[1], out[2], sizeof out[0]) != 0, "relative and saturation output identical");
}

static void test_optimised_matches_exact(const uint8_t *prn, size_t prn_n) {
    uint16_t in[CHART_COUNT * 3], fast[CHART_COUNT * 3], exact[CHART_COUNT * 3];
    double lab_fast[CHART_COUNT * 3], lab_exact[CHART_COUNT * 3], delta[CHART_COUNT];
    make_chart16(in);
    for (int intent = 0; intent < 3; intent++) {
        for (int bpc = 0; bpc < 2; bpc++) {
            selphy_transform *f = make(NULL, 0, prn, prn_n, intent, bpc, 0);
            selphy_transform *x = make(NULL, 0, prn, prn_n, intent, bpc, 1);
            if (!f || !x) { selphy_transform_free(f); selphy_transform_free(x); continue; }
            selphy_transform_apply_rgb16(f, in, fast, CHART_COUNT);
            selphy_transform_apply_rgb16(x, in, exact, CHART_COUNT);
            CHECK(selphy_printer_predict_lab(prn, prn_n, (selphy_intent)intent, fast, lab_fast, CHART_COUNT) == SELPHY_OK, "predict fast");
            CHECK(selphy_printer_predict_lab(prn, prn_n, (selphy_intent)intent, exact, lab_exact, CHART_COUNT) == SELPHY_OK, "predict exact");
            double sum = 0;
            for (int i = 0; i < CHART_COUNT; i++) {
                delta[i] = selphy_delta_e2000(lab_fast + i * 3, lab_exact + i * 3);
                sum += delta[i];
            }
            qsort(delta, CHART_COUNT, sizeof(double), cmp_double);
            printf("optimised-vs-exact %-10s bpc=%d: mean=%.3f max=%.3f dE00\n", intent_name(intent), bpc, sum / CHART_COUNT, delta[CHART_COUNT - 1]);
            CHECK(sum / CHART_COUNT <= 0.1, "%s bpc=%d mean dE00 %.3f", intent_name(intent), bpc, sum / CHART_COUNT);
            CHECK(delta[CHART_COUNT - 1] <= 0.5, "%s bpc=%d max dE00 %.3f", intent_name(intent), bpc, delta[CHART_COUNT - 1]);
            selphy_transform_free(f);
            selphy_transform_free(x);
        }
    }
}

/* Closed-loop check against the profile's own forward model (relative colorimetric,
   no BPC): the printer, fed the corrected values, should reproduce the intended Lab.
   - reproducible patches (neutrals with L* >= 27, skin tones): dE00 <= 0.5;
   - no patch may be worse than sending the uncorrected values (+0.05 slack);
   - overall mean must be at most half of the uncorrected mean.
   Out-of-gamut primaries and near-black patches are deliberately not asserted
   individually: the printer physically cannot reproduce them. */
static void test_closed_loop_model(const uint8_t *prn, size_t prn_n) {
    uint16_t in[CHART_COUNT * 3], out[CHART_COUNT * 3];
    double intended[CHART_COUNT * 3], corrected[CHART_COUNT * 3], baseline[CHART_COUNT * 3];
    make_chart16(in);
    selphy_transform *t = make(NULL, 0, prn, prn_n, SELPHY_INTENT_RELATIVE_COLORIMETRIC, 0, 1);
    if (!t) return;
    selphy_transform_apply_rgb16(t, in, out, CHART_COUNT);
    selphy_transform_free(t);
    CHECK(selphy_source_to_lab(NULL, 0, in, intended, CHART_COUNT) == SELPHY_OK, "source lab");
    CHECK(selphy_printer_predict_lab(prn, prn_n, SELPHY_INTENT_RELATIVE_COLORIMETRIC, out, corrected, CHART_COUNT) == SELPHY_OK, "corrected lab");
    CHECK(selphy_printer_predict_lab(prn, prn_n, SELPHY_INTENT_RELATIVE_COLORIMETRIC, in, baseline, CHART_COUNT) == SELPHY_OK, "baseline lab");

    double sum_corrected = 0, sum_baseline = 0;
    for (int i = 0; i < CHART_COUNT; i++) {
        double dc = selphy_delta_e2000(corrected + i * 3, intended + i * 3);
        double db = selphy_delta_e2000(baseline + i * 3, intended + i * 3);
        sum_corrected += dc;
        sum_baseline += db;
        CHECK(dc <= db + 0.05, "patch %d worse than uncorrected: %.2f vs %.2f", i, dc, db);
    }
    for (size_t k = 0; k < sizeof neutral_patches / sizeof *neutral_patches; k++) {
        int i = neutral_patches[k];
        double dc = selphy_delta_e2000(corrected + i * 3, intended + i * 3);
        CHECK(dc <= 0.5, "neutral patch %d dE00 %.2f", i, dc);
    }
    for (size_t k = 0; k < sizeof skin_patches / sizeof *skin_patches; k++) {
        int i = skin_patches[k];
        double dc = selphy_delta_e2000(corrected + i * 3, intended + i * 3);
        CHECK(dc <= 0.5, "skin patch %d dE00 %.2f", i, dc);
    }
    printf("closed loop relative/BPC off: mean dE00 corrected=%.2f uncorrected=%.2f\n", sum_corrected / CHART_COUNT, sum_baseline / CHART_COUNT);
    CHECK(sum_corrected <= 0.5 * sum_baseline, "mean dE00 %.2f not at most half of uncorrected %.2f", sum_corrected / CHART_COUNT, sum_baseline / CHART_COUNT);
}

/* Neutral ramp: predicted L* must be monotonic for every intent/BPC combination
   (no tone reversals). 0.05 L* absorbs 16-bit quantisation. */
static void test_ramp_monotonic(const uint8_t *prn, size_t prn_n) {
    uint16_t ramp[256 * 3], out[256 * 3];
    double lab[256 * 3];
    for (int i = 0; i < 256; i++)
        for (int c = 0; c < 3; c++) ramp[i * 3 + c] = (uint16_t)(i * 257);
    for (int intent = 0; intent < 3; intent++) {
        for (int bpc = 0; bpc < 2; bpc++) {
            selphy_transform *t = make(NULL, 0, prn, prn_n, intent, bpc, 0);
            if (!t) continue;
            selphy_transform_apply_rgb16(t, ramp, out, 256);
            selphy_transform_free(t);
            CHECK(selphy_printer_predict_lab(prn, prn_n, (selphy_intent)intent, out, lab, 256) == SELPHY_OK, "ramp predict");
            double max_drop = 0;
            for (int i = 1; i < 256; i++) {
                double drop = lab[(i - 1) * 3] - lab[i * 3];
                if (drop > max_drop) max_drop = drop;
            }
            CHECK(max_drop <= 0.05, "%s bpc=%d ramp L* drops by %.3f", intent_name(intent), bpc, max_drop);
            CHECK(lab[255 * 3] >= 95.0, "%s bpc=%d white L* %.1f", intent_name(intent), bpc, lab[255 * 3]);
            /* Which table was used is observable at the black end of the ramp:
               ICC v4 perceptual PCS has its reference black at L* 3.14; the relative
               and saturation tables bottom out at the printer's real black, which for a
               dye-sublimation print is far lighter (measured 17.9 and 20.5). */
            if (intent == SELPHY_INTENT_PERCEPTUAL)
                CHECK(lab[0] <= 5.0, "perceptual black L* %.1f (expected near the v4 reference black 3.14)", lab[0]);
            else
                CHECK(lab[0] >= 10.0, "%s black L* %.1f (expected the printer's real black)", intent_name(intent), lab[0]);
        }
    }
}

/* 8-bit convenience path equals "expand to 16 bit, convert, round once", for any
   buffer length (exercises chunk boundaries). */
static void test_apply8_consistency(const uint8_t *prn, size_t prn_n) {
    const size_t count = 10007; /* not a multiple of the internal chunk size */
    uint8_t *in8 = (uint8_t *)malloc(count * 3), *out8 = (uint8_t *)malloc(count * 3);
    uint16_t *in16 = (uint16_t *)malloc(count * 6), *out16 = (uint16_t *)malloc(count * 6);
    unsigned seed = 12345u;
    for (size_t i = 0; i < count * 3; i++) {
        seed = seed * 1664525u + 1013904223u;
        in8[i] = (uint8_t)(seed >> 24);
        in16[i] = (uint16_t)(in8[i] * 257u);
    }
    selphy_transform *t = make(NULL, 0, prn, prn_n, 1, 1, 0);
    if (t) {
        selphy_transform_apply_rgb8(t, in8, out8, count);
        selphy_transform_apply_rgb16(t, in16, out16, count);
        size_t mismatches = 0;
        for (size_t i = 0; i < count * 3; i++) {
            uint8_t expected = (uint8_t)(((uint32_t)out16[i] * 255u + 32767u) / 65535u);
            if (out8[i] != expected) mismatches++;
        }
        CHECK(mismatches == 0, "%zu of %zu samples differ between 8-bit and 16-bit paths", mismatches, count * 3);
        selphy_transform_free(t);
    }
    free(in8); free(out8); free(in16); free(out16);
}

/* The source profile must be honoured: a wide-gamut (Adobe RGB 1998-like) source
   must give different device values than sRGB for saturated colours, but the same
   neutral axis. */
static void test_wide_gamut_source(const uint8_t *prn, size_t prn_n) {
    cmsCIExyY d65 = {0.3127, 0.3290, 1.0};
    cmsCIExyYTRIPLE primaries = {{0.6400, 0.3300, 1.0}, {0.2100, 0.7100, 1.0}, {0.1500, 0.0600, 1.0}};
    cmsToneCurve *gamma = cmsBuildGamma(NULL, 2.19921875);
    cmsToneCurve *curves[3] = {gamma, gamma, gamma};
    cmsHPROFILE adobe = cmsCreateRGBProfile(&d65, &primaries, curves);
    cmsFreeToneCurve(gamma);
    cmsUInt32Number size = 0;
    cmsSaveProfileToMem(adobe, NULL, &size);
    uint8_t *bytes = (uint8_t *)malloc(size);
    cmsSaveProfileToMem(adobe, bytes, &size);
    cmsCloseProfile(adobe);

    uint16_t in[2 * 3] = {0, (uint16_t)(200 * 257), 0, (uint16_t)(128 * 257), (uint16_t)(128 * 257), (uint16_t)(128 * 257)};
    uint16_t out_wide[6], out_srgb[6];
    selphy_transform *wide = make(bytes, size, prn, prn_n, 1, 0, 1);
    selphy_transform *srgb = make(NULL, 0, prn, prn_n, 1, 0, 1);
    if (wide && srgb) {
        selphy_transform_apply_rgb16(wide, in, out_wide, 2);
        selphy_transform_apply_rgb16(srgb, in, out_srgb, 2);
        CHECK(memcmp(out_wide, out_srgb, 3 * sizeof(uint16_t)) != 0, "saturated green must differ between wide-gamut and sRGB sources");
        double lab_wide[3], lab_srgb[3];
        selphy_printer_predict_lab(prn, prn_n, SELPHY_INTENT_RELATIVE_COLORIMETRIC, out_wide + 3, lab_wide, 1);
        selphy_printer_predict_lab(prn, prn_n, SELPHY_INTENT_RELATIVE_COLORIMETRIC, out_srgb + 3, lab_srgb, 1);
        double de = selphy_delta_e2000(lab_wide, lab_srgb);
        /* Gamma 2.2 vs the sRGB curve differ slightly on the neutral axis; 2 dE00 is a loose bound. */
        CHECK(de <= 2.0, "mid-gray differs by dE00 %.2f between sources", de);
    }
    selphy_transform_free(wide);
    selphy_transform_free(srgb);
    free(bytes);
}


/* ---- Soft-proof preview ------------------------------------------------------------- */

static selphy_preview *make_preview(const uint8_t *prn, size_t prn_n, int paper, int bpc) {
    selphy_preview_options o = {paper, bpc};
    selphy_preview *p = NULL;
    selphy_status s = selphy_preview_create(prn, prn_n, NULL, 0, &o, &p);
    CHECK(s == SELPHY_OK && p != NULL, "preview create(paper=%d,bpc=%d): %s", paper, bpc, selphy_status_message(s));
    return p;
}

static void test_preview_error_paths(const uint8_t *prn, size_t prn_n) {
    selphy_preview_options o = {0, 0};
    selphy_preview *p = NULL;
    CHECK(selphy_preview_create(prn, prn_n, NULL, 0, NULL, &p) == SELPHY_ERR_ARGUMENT, "NULL options");
    CHECK(selphy_preview_create(prn, prn_n, NULL, 0, &o, NULL) == SELPHY_ERR_ARGUMENT, "NULL out");
    CHECK(selphy_preview_create(NULL, 0, NULL, 0, &o, &p) == SELPHY_ERR_ARGUMENT, "NULL printer");
    CHECK(selphy_preview_create(prn, prn_n / 2, NULL, 0, &o, &p) == SELPHY_ERR_PRINTER_PROFILE, "truncated printer");
    uint8_t garbage[200];
    memset(garbage, 7, sizeof garbage);
    CHECK(selphy_preview_create(prn, prn_n, garbage, sizeof garbage, &o, &p) == SELPHY_ERR_DISPLAY_PROFILE, "garbage display");
    CHECK(selphy_preview_create(prn, prn_n, prn, prn_n, &o, &p) == SELPHY_ERR_DISPLAY_PROFILE,
          "a printer profile must not be accepted as display profile");
    CHECK(p == NULL, "no preview on error");
    /* Calling apply with NULLs must not crash and must zero the counter. */
    size_t clipped = 99;
    selphy_preview_apply_rgb8(NULL, NULL, NULL, 10, &clipped);
    CHECK(clipped == 0, "counter reset on invalid call");
    selphy_preview_free(NULL);
}

/* Reference: the preview must agree with the independent A2B prediction (Lab) for colours
   inside the display gamut. Neutral steps and skin tones are inside sRGB. */
static void test_preview_matches_model(const uint8_t *prn, size_t prn_n) {
    selphy_preview *p = make_preview(prn, prn_n, 0, 0);
    if (!p) return;
    uint8_t device[CHART_COUNT * 3], shown[CHART_COUNT * 3];
    uint16_t device16[CHART_COUNT * 3], shown16[CHART_COUNT * 3];
    make_chart16(device16);
    for (int i = 0; i < CHART_COUNT * 3; i++) device[i] = (uint8_t)(device16[i] / 257);
    selphy_preview_apply_rgb8(p, device, shown, CHART_COUNT, NULL);
    for (int i = 0; i < CHART_COUNT * 3; i++) shown16[i] = (uint16_t)(shown[i] * 257);
    double predicted[CHART_COUNT * 3], displayed[CHART_COUNT * 3];
    CHECK(selphy_printer_predict_lab(prn, prn_n, SELPHY_INTENT_RELATIVE_COLORIMETRIC, device16, predicted, CHART_COUNT) == SELPHY_OK, "predict");
    CHECK(selphy_source_to_lab(NULL, 0, shown16, displayed, CHART_COUNT) == SELPHY_OK, "display->lab");
    int groups[2] = {0, 0};
    const int *lists[2] = {neutral_patches, skin_patches};
    const int counts[2] = {6, 3};
    for (int g = 0; g < 2; g++)
        for (int k = 0; k < counts[g]; k++) {
            int i = lists[g][k];
            double de = selphy_delta_e2000(predicted + i * 3, displayed + i * 3);
            printf("preview model patch %d: dE00=%.3f\n", i, de);
            /* 8-bit rounding of the display value plus the 16-bit table precision. */
            CHECK(de <= 1.0, "preview vs A2B model patch %d: dE00 %.3f", i, de);
            groups[g]++;
        }
    selphy_preview_free(p);
}

/* Closed loop: preview(corrected) must look like the original; preview(uncorrected) must not. */
static void test_preview_closed_loop(const uint8_t *prn, size_t prn_n) {
    selphy_preview *p = make_preview(prn, prn_n, 0, 0);
    selphy_transform *t = make(NULL, 0, prn, prn_n, SELPHY_INTENT_RELATIVE_COLORIMETRIC, 0, 0);
    if (!p || !t) { selphy_preview_free(p); selphy_transform_free(t); return; }
    uint16_t src16[CHART_COUNT * 3];
    uint8_t src8[CHART_COUNT * 3], corrected[CHART_COUNT * 3], with[CHART_COUNT * 3], without[CHART_COUNT * 3];
    make_chart16(src16);
    for (int i = 0; i < CHART_COUNT * 3; i++) src8[i] = (uint8_t)(src16[i] / 257);
    selphy_transform_apply_rgb8(t, src8, corrected, CHART_COUNT);
    selphy_preview_apply_rgb8(p, corrected, with, CHART_COUNT, NULL);
    selphy_preview_apply_rgb8(p, src8, without, CHART_COUNT, NULL);

    uint16_t with16[CHART_COUNT * 3], without16[CHART_COUNT * 3];
    for (int i = 0; i < CHART_COUNT * 3; i++) { with16[i] = (uint16_t)(with[i] * 257); without16[i] = (uint16_t)(without[i] * 257); }
    double original[CHART_COUNT * 3], labWith[CHART_COUNT * 3], labWithout[CHART_COUNT * 3];
    CHECK(selphy_source_to_lab(NULL, 0, src16, original, CHART_COUNT) == SELPHY_OK, "original lab");
    CHECK(selphy_source_to_lab(NULL, 0, with16, labWith, CHART_COUNT) == SELPHY_OK, "with lab");
    CHECK(selphy_source_to_lab(NULL, 0, without16, labWithout, CHART_COUNT) == SELPHY_OK, "without lab");
    double sumWith = 0, sumWithout = 0;
    for (int i = 0; i < CHART_COUNT; i++) {
        sumWith += selphy_delta_e2000(original + i * 3, labWith + i * 3);
        sumWithout += selphy_delta_e2000(original + i * 3, labWithout + i * 3);
    }
    printf("preview closed loop: mean dE00 with correction=%.2f, without=%.2f\n", sumWith / CHART_COUNT, sumWithout / CHART_COUNT);
    CHECK(sumWith <= 0.5 * sumWithout, "preview with correction must be at least twice as close to the original");
    const int *lists[2] = {neutral_patches, skin_patches};
    const int counts[2] = {6, 3};
    for (int g = 0; g < 2; g++)
        for (int k = 0; k < counts[g]; k++) {
            int i = lists[g][k];
            double de = selphy_delta_e2000(original + i * 3, labWith + i * 3);
            CHECK(de <= 1.0, "preview of corrected vs original, patch %d: dE00 %.3f", i, de);
        }
    selphy_preview_free(p);
    selphy_transform_free(t);
}

static void test_preview_white_and_black(const uint8_t *prn, size_t prn_n) {
    selphy_preview *rel = make_preview(prn, prn_n, 0, 0);
    selphy_preview *bpc = make_preview(prn, prn_n, 0, 1);
    selphy_preview *abs_ = make_preview(prn, prn_n, 1, 0);
    if (!rel || !bpc || !abs_) { selphy_preview_free(rel); selphy_preview_free(bpc); selphy_preview_free(abs_); return; }
    const uint8_t white[3] = {255, 255, 255}, black[3] = {0, 0, 0};
    uint8_t out[3];
    selphy_preview_apply_rgb8(rel, white, out, 1, NULL);
    printf("preview relative white = %d %d %d\n", out[0], out[1], out[2]);
    CHECK(out[0] >= 250 && out[1] >= 250 && out[2] >= 250, "relative: paper white must map to display white");
    int relWhiteMin = out[0] < out[1] ? (out[0] < out[2] ? out[0] : out[2]) : (out[1] < out[2] ? out[1] : out[2]);
    selphy_preview_apply_rgb8(abs_, white, out, 1, NULL);
    printf("preview absolute white = %d %d %d\n", out[0], out[1], out[2]);
    int absWhiteMin = out[0] < out[1] ? (out[0] < out[2] ? out[0] : out[2]) : (out[1] < out[2] ? out[1] : out[2]);
    CHECK(absWhiteMin < relWhiteMin, "paper-white simulation must show a tinted/darker paper (min %d vs %d)", absWhiteMin, relWhiteMin);
    selphy_preview_apply_rgb8(rel, black, out, 1, NULL);
    printf("preview relative black = %d %d %d\n", out[0], out[1], out[2]);
    /* The printer's own black is only L*~18 (with a bluish cast in this profile): clearly
       lifted from the display black, but still dark. */
    int relSum = out[0] + out[1] + out[2];
    CHECK(relSum >= 60 && relSum <= 240, "printer black is lifted but dark (got %d %d %d)", out[0], out[1], out[2]);
    selphy_preview_apply_rgb8(bpc, black, out, 1, NULL);
    printf("preview BPC black = %d %d %d\n", out[0], out[1], out[2]);
    int bpcSum = out[0] + out[1] + out[2];
    CHECK(bpcSum * 2 <= relSum, "BPC must clearly darken the printer black (%d vs %d)", bpcSum, relSum);
    selphy_preview_free(rel);
    selphy_preview_free(bpc);
    selphy_preview_free(abs_);
}

static void test_preview_gamut_report_and_chunking(const uint8_t *prn, size_t prn_n) {
    selphy_preview *p = make_preview(prn, prn_n, 0, 0);
    if (!p) return;
    /* Coarse sweep of the whole device cube. */
    enum { STEPS = 9, TOTAL = STEPS * STEPS * STEPS };
    static uint8_t cube[TOTAL * 3], shown[TOTAL * 3];
    int n = 0;
    for (int r = 0; r < STEPS; r++) for (int g = 0; g < STEPS; g++) for (int b = 0; b < STEPS; b++) {
        cube[n * 3] = (uint8_t)(r * 255 / (STEPS - 1));
        cube[n * 3 + 1] = (uint8_t)(g * 255 / (STEPS - 1));
        cube[n * 3 + 2] = (uint8_t)(b * 255 / (STEPS - 1));
        n++;
    }
    size_t clipped = 0;
    selphy_preview_apply_rgb8(p, cube, shown, TOTAL, &clipped);
    printf("preview gamut sweep: %zu of %d device colours fall outside sRGB\n", clipped, TOTAL);
    CHECK(clipped > 0 && clipped < TOTAL, "some, not all, device colours are outside the display gamut (%zu)", clipped);

    /* Neutral axis never clips. */
    uint8_t gray[256 * 3], grayShown[256 * 3];
    for (int i = 0; i < 256; i++) gray[i * 3] = gray[i * 3 + 1] = gray[i * 3 + 2] = (uint8_t)i;
    selphy_preview_apply_rgb8(p, gray, grayShown, 256, &clipped);
    CHECK(clipped == 0, "neutral ramp must stay inside the display gamut (%zu clipped)", clipped);

    /* Chunk boundary: one big call equals pixel-by-pixel calls. */
    enum { BIG = 10007 };
    static uint8_t in[BIG * 3], big[BIG * 3], single[3];
    uint32_t seed = 1;
    for (int i = 0; i < BIG * 3; i++) { seed = seed * 1664525u + 1013904223u; in[i] = (uint8_t)(seed >> 24); }
    selphy_preview_apply_rgb8(p, in, big, BIG, NULL);
    int mismatches = 0;
    for (int i = 0; i < BIG; i++) {
        selphy_preview_apply_rgb8(p, in + i * 3, single, 1, NULL);
        if (memcmp(single, big + i * 3, 3) != 0) mismatches++;
    }
    CHECK(mismatches == 0, "chunked and single-pixel preview differ in %d pixels", mismatches);
    selphy_preview_free(p);
}


/* ---- Per-photo checks ----------------------------------------------------------------- */

static void correct8(const uint8_t *prn, size_t prn_n, const uint8_t *src, uint8_t *dst, size_t n) {
    selphy_transform *t = make(NULL, 0, prn, prn_n, SELPHY_INTENT_RELATIVE_COLORIMETRIC, 0, 0);
    if (t) { selphy_transform_apply_rgb8(t, src, dst, n); selphy_transform_free(t); }
}

static void corrected_black(const uint8_t *prn, size_t prn_n, uint8_t out[3]) {
    const uint8_t black[3] = {0, 0, 0};
    correct8(prn, prn_n, black, out, 1);
}

static void test_analysis_error_paths(const uint8_t *prn, size_t prn_n) {
    uint8_t px[3] = {10, 20, 30}, kb[3] = {30, 20, 0};
    selphy_photo_stats st;
    CHECK(selphy_analyze_photo(prn, prn_n, px, px, 1, kb, NULL, NULL) == SELPHY_ERR_ARGUMENT, "NULL stats");
    CHECK(selphy_analyze_photo(prn, prn_n, NULL, px, 1, kb, NULL, &st) == SELPHY_ERR_ARGUMENT, "NULL source");
    CHECK(selphy_analyze_photo(prn, prn_n, px, NULL, 1, kb, NULL, &st) == SELPHY_ERR_ARGUMENT, "NULL device");
    CHECK(selphy_analyze_photo(prn, prn_n, px, px, 0, kb, NULL, &st) == SELPHY_ERR_ARGUMENT, "no pixels");
    CHECK(selphy_analyze_photo(prn, prn_n, px, px, 1, NULL, NULL, &st) == SELPHY_ERR_ARGUMENT, "NULL black");
    CHECK(selphy_analyze_photo(prn, prn_n / 2, px, px, 1, kb, NULL, &st) == SELPHY_ERR_PRINTER_PROFILE, "truncated printer");
    CHECK(selphy_analyze_photo(NULL, 0, px, px, 1, kb, NULL, &st) == SELPHY_ERR_ARGUMENT, "NULL printer");
}

/* White and light neutral: nothing to report. */
static void test_analysis_white_and_midgrey(const uint8_t *prn, size_t prn_n) {
    enum { N = 64 };
    uint8_t src[N * 3], dev[N * 3];
    for (int i = 0; i < N; i++) src[i * 3] = src[i * 3 + 1] = src[i * 3 + 2] = (i % 2) ? 255 : 128;
    correct8(prn, prn_n, src, dev, N);
    selphy_photo_stats st;
    uint8_t kb[3];
    corrected_black(prn, prn_n, kb);
    CHECK(selphy_analyze_photo(prn, prn_n, src, dev, N, kb, NULL, &st) == SELPHY_OK, "analyze");
    printf("analysis white+grey: mean=%.3f p95=%.3f max=%.3f darkest L=%.2f neutral=%.2f chroma95=%.2f\n",
           st.mean_de, st.p95_de, st.max_de, st.darkest_tone_l, st.neutral_share, st.neutral_p95_chroma);
    CHECK(st.mean_de < 0.5 && st.max_de < 1.0, "white and mid grey are reproduced (mean %.3f max %.3f)", st.mean_de, st.max_de);
    CHECK(st.share_not_reproducible == 0.0, "nothing is unreproducible");
    CHECK(st.share_below_darkest_tone == 0.0, "nothing is below the darkest tone");
    CHECK(st.neutral_share == 1.0, "all pixels neutral");
    CHECK(st.neutral_p95_chroma >= 0.0 && st.neutral_p95_chroma <= 1.0, "residual chroma small (%.2f)", st.neutral_p95_chroma);
    CHECK(st.darkest_tone_l > 15.0 && st.darkest_tone_l < 20.0, "darkest reproducible tone L* about 18 (%.2f)", st.darkest_tone_l);
}

/* Full neutral ramp: shadow share checked against an independent computation. */
static void test_analysis_neutral_ramp(const uint8_t *prn, size_t prn_n) {
    uint8_t src[256 * 3], dev[256 * 3];
    for (int i = 0; i < 256; i++) src[i * 3] = src[i * 3 + 1] = src[i * 3 + 2] = (uint8_t)i;
    correct8(prn, prn_n, src, dev, 256);
    uint8_t kb[3] = {dev[0], dev[1], dev[2]};   /* the corrected source black is ramp level 0 */
    selphy_photo_stats st;
    CHECK(selphy_analyze_photo(prn, prn_n, src, dev, 256, kb, NULL, &st) == SELPHY_OK, "analyze");

    uint16_t kb16[3] = {(uint16_t)(kb[0] * 257), (uint16_t)(kb[1] * 257), (uint16_t)(kb[2] * 257)}, s16[256 * 3];
    for (int i = 0; i < 256 * 3; i++) s16[i] = (uint16_t)(src[i] * 257);
    double black[3], lab[256 * 3];
    CHECK(selphy_printer_predict_lab(prn, prn_n, SELPHY_INTENT_RELATIVE_COLORIMETRIC, kb16, black, 1) == SELPHY_OK, "black");
    CHECK(selphy_source_to_lab(NULL, 0, s16, lab, 256) == SELPHY_OK, "lab");
    int below = 0;
    for (int i = 0; i < 256; i++) if (lab[i * 3] < black[0]) below++;
    printf("analysis ramp: darkest tone L*=%.2f, levels below = %d/256, stats say %.4f; not reproducible %.3f; chroma95 %.2f; mean %.2f p95 %.2f\n",
           st.darkest_tone_l, below, st.share_below_darkest_tone, st.share_not_reproducible, st.neutral_p95_chroma, st.mean_de, st.p95_de);
    CHECK(fabs(st.darkest_tone_l - black[0]) < 0.05, "darkest tone matches the A2B of the corrected black");
    CHECK(fabs(st.share_below_darkest_tone - below / 256.0) < 1e-9, "shadow share differs from the independent count");
    CHECK(below >= 30 && below <= 60, "about the darkest 40 levels are below the darkest tone (%d)", below);
    CHECK(st.neutral_share == 1.0, "ramp is neutral");
    CHECK(st.neutral_p95_chroma >= 0.0 && st.neutral_p95_chroma <= 1.2, "reproducible neutrals stay neutral (C* %.2f)", st.neutral_p95_chroma);
    CHECK(st.share_not_reproducible >= st.share_below_darkest_tone * 0.5 && st.share_not_reproducible <= 0.30,
          "unreproducible share plausible (%.3f)", st.share_not_reproducible);
    CHECK(st.p95_de >= st.mean_de && st.max_de >= st.p95_de - 0.05, "ordering mean <= p95 <= max");

    /* Chroma is measured on the predicted print, not on the original: sent uncorrected, the
       same neutral ramp must show a clearly larger residual tint. */
    selphy_photo_stats raw;
    CHECK(selphy_analyze_photo(prn, prn_n, src, src, 256, kb, NULL, &raw) == SELPHY_OK, "analyze uncorrected ramp");
    printf("analysis ramp uncorrected: chroma95 %.2f (corrected %.2f)\n", raw.neutral_p95_chroma, st.neutral_p95_chroma);
    CHECK(raw.neutral_p95_chroma > 2.0 && raw.neutral_p95_chroma > 2.0 * st.neutral_p95_chroma,
          "uncorrected neutrals show a tint (C* %.2f)", raw.neutral_p95_chroma);
}

static void test_analysis_primaries_and_map(const uint8_t *prn, size_t prn_n) {
    /* Saturated primaries are outside the printer gamut. */
    uint8_t src[3 * 3] = {255, 0, 0, 0, 255, 0, 0, 0, 255}, dev[9];
    correct8(prn, prn_n, src, dev, 3);
    selphy_photo_stats st;
    uint8_t kb[3];
    corrected_black(prn, prn_n, kb);
    CHECK(selphy_analyze_photo(prn, prn_n, src, dev, 3, kb, NULL, &st) == SELPHY_OK, "analyze");
    printf("analysis primaries: not reproducible=%.2f mean=%.2f max=%.2f\n", st.share_not_reproducible, st.mean_de, st.max_de);
    CHECK(st.share_not_reproducible == 1.0 && st.mean_de > 5.0, "pure primaries are not reproducible");
    CHECK(st.neutral_share == 0.0 && st.neutral_p95_chroma == -1.0, "no neutral pixels in primaries");

    /* Per-pixel map against the independent per-patch computation on the chart. */
    uint16_t c16[CHART_COUNT * 3];
    uint8_t c8[CHART_COUNT * 3], d8[CHART_COUNT * 3];
    float map[CHART_COUNT];
    make_chart16(c16);
    for (int i = 0; i < CHART_COUNT * 3; i++) c8[i] = (uint8_t)(c16[i] / 257);
    correct8(prn, prn_n, c8, d8, CHART_COUNT);
    CHECK(selphy_analyze_photo(prn, prn_n, c8, d8, CHART_COUNT, kb, map, &st) == SELPHY_OK, "analyze chart");
    uint16_t d16[CHART_COUNT * 3];
    for (int i = 0; i < CHART_COUNT * 3; i++) d16[i] = (uint16_t)(d8[i] * 257);
    double intended[CHART_COUNT * 3], predicted[CHART_COUNT * 3], sum = 0.0;
    CHECK(selphy_source_to_lab(NULL, 0, c16, intended, CHART_COUNT) == SELPHY_OK, "intended");
    CHECK(selphy_printer_predict_lab(prn, prn_n, SELPHY_INTENT_RELATIVE_COLORIMETRIC, d16, predicted, CHART_COUNT) == SELPHY_OK, "predicted");
    double worst = 0.0;
    for (int i = 0; i < CHART_COUNT; i++) {
        double de = selphy_delta_e2000(intended + i * 3, predicted + i * 3);
        sum += de;
        if (fabs(de - map[i]) > worst) worst = fabs(de - map[i]);
    }
    printf("analysis chart: mean=%.3f (independent %.3f), map deviation %.4f\n", st.mean_de, sum / CHART_COUNT, worst);
    CHECK(worst < 0.05, "dE map differs from the independent computation by %.4f", worst);
    CHECK(fabs(st.mean_de - sum / CHART_COUNT) < 0.05, "mean dE differs from the independent computation");

    /* The same photo sent uncorrected is clearly worse. */
    selphy_photo_stats raw;
    CHECK(selphy_analyze_photo(prn, prn_n, c8, c8, CHART_COUNT, kb, NULL, &raw) == SELPHY_OK, "analyze uncorrected");
    printf("analysis chart uncorrected: mean=%.2f vs corrected %.2f\n", raw.mean_de, st.mean_de);
    CHECK(raw.mean_de > 2.0 * st.mean_de, "uncorrected must be at least twice as far from the original");
}


/* The Lab outputs of selphy_analyze_photo_lab: same statistics as selphy_analyze_photo, values
   close to the independent (unoptimised) Lab functions, dE00 recomputed from them matches the map. */
static void test_analysis_lab_outputs(const uint8_t *prn, size_t prn_n) {
    enum { N = 512 };
    uint8_t src[N * 3], dev[N * 3];
    unsigned seed = 7;
    for (int i = 0; i < N * 3; i++) { seed = seed * 1103515245u + 12345u; src[i] = (uint8_t)(seed >> 16); }
    correct8(prn, prn_n, src, dev, N);
    uint8_t kb[3];
    corrected_black(prn, prn_n, kb);
    selphy_photo_stats a, b;
    float map_a[N], map_b[N], intended[N * 3], predicted[N * 3];
    CHECK(selphy_analyze_photo(prn, prn_n, src, dev, N, kb, map_a, &a) == SELPHY_OK, "analyze");
    CHECK(selphy_analyze_photo_lab(prn, prn_n, src, dev, N, kb, map_b, intended, predicted, &b) == SELPHY_OK, "analyze lab");
    CHECK(memcmp(&a, &b, sizeof a) == 0 && memcmp(map_a, map_b, sizeof map_a) == 0, "same stats and map with and without Lab outputs");
    CHECK(selphy_analyze_photo_lab(prn, prn_n, src, dev, N, kb, NULL, NULL, NULL, &b) == SELPHY_OK, "all outputs optional");
    CHECK(memcmp(&a, &b, sizeof a) == 0, "same stats without maps");

    uint16_t s16[N * 3], d16[N * 3];
    for (int i = 0; i < N * 3; i++) { s16[i] = (uint16_t)(src[i] * 257); d16[i] = (uint16_t)(dev[i] * 257); }
    static double ref_i[N * 3], ref_p[N * 3];
    CHECK(selphy_source_to_lab(NULL, 0, s16, ref_i, N) == SELPHY_OK, "reference intended");
    CHECK(selphy_printer_predict_lab(prn, prn_n, SELPHY_INTENT_RELATIVE_COLORIMETRIC, d16, ref_p, N) == SELPHY_OK, "reference predicted");
    double worst_i = 0, worst_p = 0, worst_de = 0;
    for (int p = 0; p < N; p++) {
        double li[3] = { intended[p * 3], intended[p * 3 + 1], intended[p * 3 + 2] };
        double lp[3] = { predicted[p * 3], predicted[p * 3 + 1], predicted[p * 3 + 2] };
        double ri[3] = { ref_i[p * 3], ref_i[p * 3 + 1], ref_i[p * 3 + 2] };
        double rp[3] = { ref_p[p * 3], ref_p[p * 3 + 1], ref_p[p * 3 + 2] };
        double di = selphy_delta_e2000(li, ri), dp = selphy_delta_e2000(lp, rp);
        double dd = fabs(selphy_delta_e2000(li, lp) - map_b[p]);
        if (di > worst_i) worst_i = di;
        if (dp > worst_p) worst_p = dp;
        if (dd > worst_de) worst_de = dd;
    }
    printf("analysis Lab outputs: worst dE00 vs reference intended %.4f, predicted %.4f; map mismatch %.5f\n", worst_i, worst_p, worst_de);
    CHECK(worst_i < 0.2 && worst_p < 0.5, "Lab outputs close to the unoptimised reference (%.4f, %.4f)", worst_i, worst_p);
    CHECK(worst_de < 1e-3, "dE00 from the Lab outputs matches the map (%.5f)", worst_de);
}

/* ---- A printed sheet checked with the scanner ------------------------------------------- */

#define SHEET_W 300
#define SHEET_H 440

/* A made-up photo with a white margin of 30 pixels: flat blocks, and a strip of fine stripes. */
static uint8_t *make_check_sheet(void) {
    uint8_t *rgb = malloc(SHEET_W * SHEET_H * 3);
    for (int y = 0; y < SHEET_H; y++) {
        for (int x = 0; x < SHEET_W; x++) {
            uint8_t *p = rgb + (y * SHEET_W + x) * 3;
            if (x < 30 || y < 30 || x >= SHEET_W - 30 || y >= SHEET_H - 30) { p[0] = p[1] = p[2] = 255; continue; }
            int block = ((y - 30) / 48) * 5 + (x - 30) / 48;
            for (int c = 0; c < 3; c++) p[c] = (uint8_t)(30 + (block * (37 + 22 * c) + 50 * c) % 200);
            if (y >= 222 && y < 270) p[0] = p[1] = p[2] = (x % 4 < 2) ? 40 : 200;
        }
    }
    return rgb;
}

/* The sheet lying in a scan under h (sheet to scan), with the scanner's own tone curve. */
static uint16_t *make_check_scan(const uint8_t *sheet, const double a[6], int w, int h, double glass) {
    uint16_t *scan = malloc((size_t)w * (size_t)h * 3 * sizeof *scan);
    double det = a[0] * a[4] - a[1] * a[3];
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            double u = x - a[2], v = y - a[5];
            int sx = (int)floor((a[4] * u - a[1] * v) / det + 0.5), sy = (int)floor((a[0] * v - a[3] * u) / det + 0.5);
            for (int c = 0; c < 3; c++) {
                double value = glass;
                if (sx >= 0 && sy >= 0 && sx < SHEET_W && sy < SHEET_H) value = sheet[(sy * SHEET_W + sx) * 3 + c] / 255.0 * 0.93;
                scan[(y * w + x) * 3 + c] = (uint16_t)(pow(value, 0.8) * 65535 + 0.5);
            }
        }
    }
    return scan;
}

static double check_misplacement(const double h[9], const double a[6]) {
    double worst = 0;
    for (int k = 0; k < 4; k++) {
        double x = (k & 1) ? SHEET_W - 30 : 30, y = (k & 2) ? SHEET_H - 30 : 30;
        selphy_point from = { x, y }, to = selphy_homography_apply(h, from);
        double d = hypot(to.x - (a[0] * x + a[1] * y + a[2]), to.y - (a[3] * x + a[4] * y + a[5]));
        if (d > worst) worst = d;
    }
    return worst;
}

static void test_check_areas(const uint8_t *prn, size_t prn_n) {
    uint8_t *sheet = make_check_sheet();
    selphy_check_area areas[16], white;
    int count = 0;
    CHECK(selphy_check_choose_areas(prn, prn_n, sheet, SHEET_W, SHEET_H, 24, 20, 16, 12, 6, areas, &count, &white) == SELPHY_OK, "choice failed");
    CHECK(count == 16, "%d areas instead of 16", count);
    int dark = 0;
    for (int i = 0; i < count; i++) {
        const selphy_check_area *a = &areas[i];
        CHECK(a->x >= 20 && a->y >= 20 && a->x + a->size <= SHEET_W - 20 && a->y + a->size <= SHEET_H - 20, "area %d too near the border", i);
        CHECK(a->spread <= 12, "area %d is not even: %.1f", i, a->spread);
        CHECK(a->y + a->size <= 222 || a->y >= 270, "area %d is on the stripes", i);
        if (a->lab[0] < 25) dark++;
        for (int j = 0; j < i; j++)
            CHECK(abs(a->x - areas[j].x) >= a->size || abs(a->y - areas[j].y) >= a->size, "areas %d and %d overlap", i, j);
        /* The expected colour is the profile's own prediction for the middle of a flat area. */
        if (a->spread < 0.01) {
            const uint8_t *p = sheet + ((a->y + a->size / 2) * SHEET_W + a->x + a->size / 2) * 3;
            uint16_t rgb[3] = { (uint16_t)(p[0] * 257), (uint16_t)(p[1] * 257), (uint16_t)(p[2] * 257) };
            double lab[3];
            selphy_printer_predict_lab(prn, prn_n, SELPHY_INTENT_RELATIVE_COLORIMETRIC, rgb, lab, 1);
            CHECK(selphy_delta_e2000(lab, a->lab) < 0.01, "area %d: wrong prediction", i);
        }
    }
    CHECK(dark <= 2, "%d dark areas", dark);
    CHECK(white.size == 12 && (white.x + 12 <= 30 || white.y + 12 <= 30 || white.x >= SHEET_W - 30 || white.y >= SHEET_H - 30), "no bare paper found");

    /* Nothing even, and nothing but paper: no areas, and no error. */
    for (int i = 0; i < SHEET_W * SHEET_H; i++) memset(sheet + i * 3, (i % SHEET_W + i / SHEET_W) % 2 ? 250 : 5, 3);
    CHECK(selphy_check_choose_areas(prn, prn_n, sheet, SHEET_W, SHEET_H, 24, 20, 16, 12, 6, areas, &count, &white) == SELPHY_OK
          && count == 0 && white.size == 0, "areas on a chequered sheet: %d", count);
    memset(sheet, 255, SHEET_W * SHEET_H * 3);
    CHECK(selphy_check_choose_areas(prn, prn_n, sheet, SHEET_W, SHEET_H, 24, 20, 16, 12, 6, areas, &count, &white) == SELPHY_OK
          && count == 0 && white.size == 12, "areas on a blank sheet: %d", count);
    CHECK(selphy_check_choose_areas(prn, prn_n, sheet, SHEET_W, SHEET_H, 24, 20, 99, 12, 6, areas, &count, &white) == SELPHY_ERR_ARGUMENT, "too many areas accepted");
    free(sheet);
}

/* On a blue sheet with a grey, a skin-coloured and a small red patch, all three are found, the grey and the skin first. */
static void test_check_area_colours(const uint8_t *prn, size_t prn_n) {
    const int w = 300, h = 400;
    const struct { int x, y, size; uint8_t rgb[3]; } patches[3] = {
        { 40, 40, 60, { 130, 130, 130 } }, { 200, 60, 60, { 205, 150, 120 } }, { 150, 300, 20, { 190, 40, 35 } } };
    uint8_t *sheet = malloc((size_t)w * (size_t)h * 3);
    for (int i = 0; i < w * h; i++) { sheet[i * 3] = 60; sheet[i * 3 + 1] = 90; sheet[i * 3 + 2] = 160; }
    for (int n = 0; n < 3; n++)
        for (int y = 0; y < patches[n].size; y++)
            for (int x = 0; x < patches[n].size; x++) memcpy(sheet + ((patches[n].y + y) * w + patches[n].x + x) * 3, patches[n].rgb, 3);
    selphy_check_area areas[4], white;
    int count = 0;
    CHECK(selphy_check_choose_areas(prn, prn_n, sheet, (size_t)w, (size_t)h, 32, 10, 4, 12, 6, areas, &count, &white) == SELPHY_OK && count == 4, "%d areas", count);
    CHECK(hypot(areas[0].lab[1], areas[0].lab[2]) < 6, "the first area is not the grey");
    CHECK(areas[1].lab[1] > 8 && areas[1].lab[2] > 8 && areas[1].size == 32, "the second area is not the skin");
    CHECK(areas[2].lab[1] > 30 || areas[3].lab[1] > 30, "the red is not among the areas");
    CHECK(areas[2].size == 16 || areas[3].size == 16, "the small patch is not a small area");
    free(sheet);
}

static void test_printer_from_lab(const uint8_t *prn, size_t prn_n) {
    const double lab[12] = { 50, 0, 0, 65, 18, 18, 50, -5, -22, 52, 90, 70 };
    uint16_t rgb[12];
    double printed[12];
    CHECK(selphy_printer_from_lab(prn, prn_n, lab, rgb, 4) == SELPHY_OK, "Lab to printer failed");
    CHECK(selphy_printer_predict_lab(prn, prn_n, SELPHY_INTENT_RELATIVE_COLORIMETRIC, rgb, printed, 4) == SELPHY_OK, "prediction failed");
    for (int i = 0; i < 3; i++) CHECK(selphy_delta_e2000(lab + i * 3, printed + i * 3) < 1, "colour %d printed %.2f dE00 off", i, selphy_delta_e2000(lab + i * 3, printed + i * 3));
    CHECK(selphy_delta_e2000(lab + 9, printed + 9) > 3, "a red out of reach passes for printable");
    CHECK(selphy_printer_from_lab(prn, prn_n, NULL, rgb, 1) == SELPHY_ERR_ARGUMENT, "NULL accepted");
    CHECK(selphy_printer_from_lab(prn, 40, lab, rgb, 1) == SELPHY_ERR_PRINTER_PROFILE, "a cut profile accepted");
}

static void test_check_align(void) {
    uint8_t *sheet = make_check_sheet();
    const int w = 420, h = 560;
    const double degrees[] = { 1.5, 92, 183, -87 };
    double out[9], match;
    for (int i = 0; i < 4; i++) {
        double t = degrees[i] * 3.14159265358979 / 180, k = 1.1, c = cos(t) * k, s = sin(t) * k;
        double a[6] = { c, -s, w / 2.0 - c * SHEET_W / 2 + s * SHEET_H / 2, s, c, h / 2.0 - s * SHEET_W / 2 - c * SHEET_H / 2 };
        uint16_t *scan = make_check_scan(sheet, a, w, h, i % 2 ? 0.05 : 0.97);
        CHECK(selphy_check_align(sheet, SHEET_W, SHEET_H, scan, w, h, NULL, out, &match) == SELPHY_OK, "alignment failed");
        CHECK(match > 0.97 && check_misplacement(out, a) < 1.5, "%.0f degrees: match %.3f, off by %.2f pixels", degrees[i], match, check_misplacement(out, a));
        /* The corners marked roughly by hand lead to the same place. */
        selphy_point corners[4];
        const double cx[4] = { 0, SHEET_W, SHEET_W, 0 }, cy[4] = { 0, 0, SHEET_H, SHEET_H };
        for (int n = 0; n < 4; n++) {
            corners[n].x = a[0] * cx[n] + a[1] * cy[n] + a[2] + (n % 2 ? 4 : -3);
            corners[n].y = a[3] * cx[n] + a[4] * cy[n] + a[5] + (n > 1 ? 4 : -2);
        }
        CHECK(selphy_check_align(sheet, SHEET_W, SHEET_H, scan, w, h, corners, out, &match) == SELPHY_OK
              && match > 0.97 && check_misplacement(out, a) < 1.5, "by hand: match %.3f, off by %.2f pixels", match, check_misplacement(out, a));
        free(scan);
    }
    /* Another photo, and an empty scanner: no match. */
    uint16_t *scan = malloc((size_t)w * (size_t)h * 3 * sizeof *scan);
    for (int i = 0; i < w * h; i++) for (int c = 0; c < 3; c++) scan[i * 3 + c] = (uint16_t)(30000 + 20000 * sin(i % w / 40.0 + c) * cos(i / w / 55.0));
    CHECK(selphy_check_align(sheet, SHEET_W, SHEET_H, scan, w, h, NULL, out, &match) == SELPHY_OK && match < SELPHY_CHECK_MATCH, "another photo matches: %.3f", match);
    for (int i = 0; i < w * h * 3; i++) scan[i] = 60000;
    CHECK(selphy_check_align(sheet, SHEET_W, SHEET_H, scan, w, h, NULL, out, &match) == SELPHY_OK && match == 0, "an empty scan matches: %.3f", match);
    CHECK(selphy_check_align(sheet, SHEET_W, SHEET_H, scan, 10, 10, NULL, out, &match) == SELPHY_ERR_ARGUMENT, "a tiny scan accepted");
    free(scan);
    free(sheet);
}

/* Two photos of the same shape in the same wide margin: the white around them must not make one pass for the other. */
static void test_check_align_wide_margin(void) {
    const int w = 420, h = 560;
    uint8_t *sheets[2];
    for (int n = 0; n < 2; n++) {
        sheets[n] = malloc(SHEET_W * SHEET_H * 3);
        memset(sheets[n], 255, SHEET_W * SHEET_H * 3);
        for (int y = 80; y < SHEET_H - 80; y++)
            for (int x = 75; x < SHEET_W - 75; x++)
                for (int c = 0; c < 3; c++)
                    sheets[n][(y * SHEET_W + x) * 3 + c] = (uint8_t)(n ? 90 + 40 * sin(y / 13.0 + c) : 90 + 40 * cos(x / 11.0) * sin(y / 31.0 + c));
    }
    const double a[6] = { 1.1, 0, w / 2.0 - 1.1 * SHEET_W / 2, 0, 1.1, h / 2.0 - 1.1 * SHEET_H / 2 };
    uint16_t *scan = make_check_scan(sheets[0], a, w, h, 0.9);
    const selphy_point corners[4] = { { a[2], a[5] }, { a[2] + 1.1 * SHEET_W, a[5] }, { a[2] + 1.1 * SHEET_W, a[5] + 1.1 * SHEET_H }, { a[2], a[5] + 1.1 * SHEET_H } };
    double out[9], match;
    CHECK(selphy_check_align(sheets[0], SHEET_W, SHEET_H, scan, w, h, NULL, out, &match) == SELPHY_OK
          && match > 0.97 && check_misplacement(out, a) < 1.5, "the right photo: match %.3f, off by %.2f pixels", match, check_misplacement(out, a));
    CHECK(selphy_check_align(sheets[1], SHEET_W, SHEET_H, scan, w, h, NULL, out, &match) == SELPHY_OK && match < 0.8, "another photo in the same margin matches: %.3f", match);
    CHECK(selphy_check_align(sheets[1], SHEET_W, SHEET_H, scan, w, h, corners, out, &match) == SELPHY_OK && match < 0.8, "the same by hand: %.3f", match);
    free(scan);
    free(sheets[0]);
    free(sheets[1]);
}

/* A homography that sends points nowhere (0/0) must not read outside the scan. */
static void test_chart_sample_degenerate(void) {
    enum { W = 8, H = 6 };
    uint16_t scan[W * H * 3], out[3] = { 1, 1, 1 };
    for (int i = 0; i < W * H * 3; i++) scan[i] = (uint16_t)(1000 + i);
    const double rect[4] = { 0, 0, 4, 4 };
    const double nowhere[9] = { 0 };
    CHECK(selphy_chart_sample(scan, W, H, nowhere, rect, 1, 0.6, 5, out) == SELPHY_OK, "degenerate homography");
    for (int c = 0; c < 3; c++) CHECK(out[c] == scan[c], "degenerate: channel %d is %u", c, out[c]);
    const double identity[9] = { 1, 0, 0, 0, 1, 0, 0, 0, 1 };
    CHECK(selphy_chart_sample(scan, W, H, identity, rect, 1, 0, 1, out) == SELPHY_OK, "identity");
    for (int c = 0; c < 3; c++) CHECK(out[c] == scan[(2 * W + 2) * 3 + c], "identity: channel %d is %u", c, out[c]);
}

/* ---- Photo adjustments ------------------------------------------------------------------- */

static uint8_t *working_icc(size_t *size) {
    *size = 0;
    CHECK(selphy_working_profile(NULL, size) == SELPHY_OK && *size > 128, "working profile size");
    uint8_t *icc = (uint8_t *)malloc(*size);
    CHECK(selphy_working_profile(icc, size) == SELPHY_OK, "working profile");
    return icc;
}

static void adjust16(selphy_adjustments a, double mean, const uint16_t *in, uint16_t *out, size_t n) {
    selphy_adjuster *adjuster = NULL;
    CHECK(selphy_adjuster_create(&a, mean, &adjuster) == SELPHY_OK && adjuster != NULL, "adjuster");
    selphy_adjuster_apply_rgb16(adjuster, in, out, n);
    selphy_adjuster_free(adjuster);
}

/* A repeatable setting: each value anywhere in its range, some left at 0. */
static selphy_adjustments random_adjustments(uint32_t *seed) {
    int v[8];
    for (int i = 0; i < 8; i++) {
        *seed = *seed * 1664525u + 1013904223u;
        const int limit = i == 0 ? SELPHY_ADJUST_EXPOSURE_MAX : SELPHY_ADJUST_MAX;
        v[i] = (*seed >> 8) % 4 == 0 ? 0 : (int)((*seed >> 12) % (uint32_t)(2 * limit + 1)) - limit;
    }
    return (selphy_adjustments){v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7]};
}

static void test_adjust_errors(void) {
    selphy_adjuster *adjuster = NULL;
    selphy_adjustments a = {0};
    CHECK(selphy_adjuster_create(NULL, 50, &adjuster) == SELPHY_ERR_ARGUMENT, "no adjustments");
    CHECK(selphy_adjuster_create(&a, 50, NULL) == SELPHY_ERR_ARGUMENT, "no place for the adjuster");
    CHECK(selphy_adjuster_create(&a, NAN, &adjuster) == SELPHY_ERR_ARGUMENT, "lightness not a number");
    a.exposure = 16;
    CHECK(selphy_adjuster_create(&a, 50, &adjuster) == SELPHY_ERR_ARGUMENT && adjuster == NULL, "exposure out of range");
    a.exposure = 0;
    a.vibrance = -101;
    CHECK(selphy_adjuster_create(&a, 50, &adjuster) == SELPHY_ERR_ARGUMENT && adjuster == NULL, "vibrance out of range");
    const uint8_t garbage[64] = {1, 2, 3};
    selphy_transform *t = NULL;
    CHECK(selphy_working_transform_create(garbage, sizeof garbage, &t) == SELPHY_ERR_SOURCE_PROFILE && t == NULL, "garbage source");
    size_t small = 10;
    uint8_t icc[10];
    CHECK(selphy_working_profile(icc, &small) == SELPHY_ERR_ARGUMENT && small > 10, "no room for the profile");
}

/* Each control moves the colours the way its name says; the ends of the scale stay. */
static void test_adjust_directions(void) {
    enum { N = 7 };
    /* sRGB: black, dark, middle and light grey, white, a dull blue, a skin tone. */
    static const uint16_t srgb[N * 3] = {0, 0, 0, 12000, 12000, 12000, 30000, 30000, 30000, 52000, 52000, 52000, 65535, 65535, 65535,
                                         24000, 28000, 33000, 50000, 34000, 25000};
    uint16_t in[N * 3], out[N * 3];
    double before[N * 3], after[N * 3];
    selphy_transform *t = NULL;
    size_t size = 0;
    uint8_t *icc = working_icc(&size);
    CHECK(selphy_working_transform_create(NULL, 0, &t) == SELPHY_OK, "to the working space");
    selphy_transform_apply_rgb16(t, srgb, in, N);
    selphy_transform_free(t);
    CHECK(selphy_source_to_lab(icc, size, in, before, N) == SELPHY_OK, "Lab before");
    static const struct { selphy_adjustments a; int pixel, channel, sign; const char *name; } cases[] = {
        {{10, 0, 0, 0, 0, 0, 0, 0}, 2, 0, 1, "+1 EV lightens"}, {{-10, 0, 0, 0, 0, 0, 0, 0}, 2, 0, -1, "-1 EV darkens"},
        {{0, 60, 0, 0, 0, 0, 0, 0}, 3, 0, 1, "contrast lightens the lights"}, {{0, 60, 0, 0, 0, 0, 0, 0}, 1, 0, -1, "contrast darkens the darks"},
        {{0, -60, 0, 0, 0, 0, 0, 0}, 3, 0, -1, "less contrast darkens the lights"},
        {{0, 0, 60, 0, 0, 0, 0, 0}, 3, 0, 1, "highlights up"}, {{0, 0, -60, 0, 0, 0, 0, 0}, 3, 0, -1, "highlights down"},
        {{0, 0, 0, 60, 0, 0, 0, 0}, 2, 0, 1, "midtones up"}, {{0, 0, 0, 0, 60, 0, 0, 0}, 1, 0, 1, "shadows up"},
        {{0, 0, 0, 0, -60, 0, 0, 0}, 1, 0, -1, "shadows down"},
        {{0, 0, 0, 0, 0, 60, 0, 0}, 2, 2, 1, "warmer is yellower"}, {{0, 0, 0, 0, 0, -60, 0, 0}, 2, 2, -1, "colder is bluer"},
        {{0, 0, 0, 0, 0, 0, 60, 0}, 2, 1, 1, "tint towards magenta"}, {{0, 0, 0, 0, 0, 0, -60, 0}, 2, 1, -1, "tint towards green"},
        {{0, 0, 0, 0, 0, 0, 0, 60}, 5, 2, -1, "vibrance: a bluer blue"}, {{0, 0, 0, 0, 0, 0, 0, -60}, 5, 2, 1, "less vibrance: a duller blue"}};
    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        adjust16(cases[i].a, 50, in, out, N);
        CHECK(selphy_source_to_lab(icc, size, out, after, N) == SELPHY_OK, "Lab after");
        const int k = cases[i].pixel * 3 + cases[i].channel;
        CHECK((after[k] - before[k]) * cases[i].sign > 1.0, "%s: %.2f -> %.2f", cases[i].name, before[k], after[k]);
        CHECK(fabs(after[0]) < 0.05, "%s: black stays (L* %.3f)", cases[i].name, after[0]);
        if (cases[i].a.exposure >= 0)
            CHECK(selphy_delta_e2000(before + 12, after + 12) < 0.05, "%s: white stays", cases[i].name);
        if (cases[i].a.temperature == 0 && cases[i].a.tint == 0)
            for (int g = 1; g < 4; g++)
                CHECK(hypot(after[g * 3 + 1], after[g * 3 + 2]) < 0.2, "%s: grey %d stays grey", cases[i].name, g);
    }
    /* A real EV: one stop less halves the light. */
    adjust16((selphy_adjustments){.exposure = -10}, 50, in, out, N);
    for (int p = 2; p < N; p++) {
        const double ratio = pow(out[p * 3 + 1] / 65535.0, 2.19921875) / pow(in[p * 3 + 1] / 65535.0, 2.19921875);
        CHECK(fabs(ratio - 0.5) < 0.001, "-1 EV: pixel %d at %.4f of its light", p, ratio);
    }
    /* All at 0: at most rounding. */
    adjust16((selphy_adjustments){0}, 50, in, out, N);
    for (int i = 0; i < N * 3; i++) CHECK(abs(out[i] - in[i]) <= 40, "nothing changed: value %d, %u -> %u", i, in[i], out[i]);
    free(icc);
}

/* Whatever is chosen, and however extreme: a grey ramp never turns back, up to the printer's own values. */
static void test_adjust_monotonic(const uint8_t *prn, size_t prn_n) {
    enum { N = 1024 };
    static uint16_t in[N * 3], out[N * 3], again[N * 3], device[N * 3];
    static double lab[N * 3];
    for (int i = 0; i < N; i++) in[i * 3] = in[i * 3 + 1] = in[i * 3 + 2] = (uint16_t)(i * 65535 / (N - 1));
    size_t size = 0;
    uint8_t *icc = working_icc(&size);
    selphy_transform *print = make(icc, size, prn, prn_n, SELPHY_INTENT_PERCEPTUAL, 1, 0);
    uint32_t seed = 2027;
    double steepest = 0;
    for (int trial = 0; trial < 60; trial++) {
        const selphy_adjustments a = random_adjustments(&seed);
        adjust16(a, 10 + trial * 80.0 / 59, in, out, N);
        memcpy(again, in, sizeof in);
        adjust16(a, 10 + trial * 80.0 / 59, again, again, N);
        CHECK(memcmp(out, again, sizeof out) == 0, "trial %d: the same in place", trial);
        CHECK(selphy_source_to_lab(icc, size, out, lab, N) == SELPHY_OK, "Lab");
        double back = 0, step = 0;
        for (int i = 1; i < N; i++) {
            back = fmax(back, lab[(i - 1) * 3] - lab[i * 3]);
            step = fmax(step, lab[i * 3] - lab[(i - 1) * 3]);
        }
        steepest = fmax(steepest, step);
        CHECK(back < 0.02, "trial %d: tones turned back by %.3f L*", trial, back);
        selphy_transform_apply_rgb16(print, out, device, N);
        CHECK(selphy_printer_predict_lab(prn, prn_n, SELPHY_INTENT_RELATIVE_COLORIMETRIC, device, lab, N) == SELPHY_OK, "print");
        back = 0;
        for (int i = 1; i < N; i++) back = fmax(back, lab[(i - 1) * 3] - lab[i * 3]);
        CHECK(back < 0.35, "trial %d: the print's tones turned back by %.3f L*", trial, back);
    }
    printf("adjusted grey ramps: largest step %.2f L* of 1024\n", steepest);
    selphy_transform_free(print);
    free(icc);
}

/* The purest colours of the working space, which a ProPhoto photo can hold and which are almost black (or white) by their
   luminance: the first step of a control must not turn a bright blue black. */
static void test_adjust_pure_colours(void) {
    enum { SIDE = 18, N = SIDE * SIDE * SIDE };
    static uint16_t in[N * 3], out[N * 3];
    for (int i = 0; i < N; i++) {
        in[i * 3] = (uint16_t)(i / (SIDE * SIDE) * 3855);
        in[i * 3 + 1] = (uint16_t)(i / SIDE % SIDE * 3855);
        in[i * 3 + 2] = (uint16_t)(i % SIDE * 3855);
    }
    for (int control = 0; control < 8; control++) {
        for (int sign = -1; sign <= 1; sign += 2) {
            int v[8] = {0};
            v[control] = sign;
            adjust16((selphy_adjustments){v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7]}, 50, in, out, N);
            double most = 0;   /* in linear light */
            int where = 0;
            for (int i = 0; i < N * 3; i++) {
                const double change = fabs(pow(out[i] / 65535.0, 2.19921875) - pow(in[i] / 65535.0, 2.19921875));
                if (change > most) { most = change; where = i / 3; }
            }
            /* Less vibrance takes most from them: dulled, they keep the luminance they have. */
            CHECK(most < (control == 7 && sign < 0 ? 0.55 : 0.2), "control %d by %d: %u %u %u -> %u %u %u", control, sign,
                  in[where * 3], in[where * 3 + 1], in[where * 3 + 2], out[where * 3], out[where * 3 + 1], out[where * 3 + 2]);
        }
    }
    /* Dark, saturated blues and purples of an sRGB photo: no black specks among them at full vibrance. */
    enum { DARK = 40 };
    static uint16_t srgb[DARK * DARK * 3], dark[DARK * DARK * 3], vivid[DARK * DARK * 3];
    static double before[DARK * DARK * 3], after[DARK * DARK * 3];
    for (int i = 0; i < DARK * DARK; i++) {
        srgb[i * 3] = (uint16_t)(i / DARK * 257);
        srgb[i * 3 + 1] = 0;
        srgb[i * 3 + 2] = (uint16_t)((i % DARK + 20) * 257);
    }
    size_t size = 0;
    uint8_t *icc = working_icc(&size);
    selphy_transform *t = NULL;
    CHECK(selphy_working_transform_create(NULL, 0, &t) == SELPHY_OK, "to the working space");
    selphy_transform_apply_rgb16(t, srgb, dark, DARK * DARK);
    selphy_transform_free(t);
    adjust16((selphy_adjustments){.vibrance = 100}, 50, dark, vivid, DARK * DARK);
    CHECK(selphy_source_to_lab(icc, size, dark, before, DARK * DARK) == SELPHY_OK
          && selphy_source_to_lab(icc, size, vivid, after, DARK * DARK) == SELPHY_OK, "Lab");
    for (int i = 0; i < DARK * DARK; i++)
        CHECK(hypot(after[i * 3 + 1], after[i * 3 + 2]) > hypot(before[i * 3 + 1], before[i * 3 + 2]), "sRGB %d 0 %d: not livelier, %.1f %.1f %.1f",
              srgb[i * 3] / 257, srgb[i * 3 + 2] / 257, after[i * 3], after[i * 3 + 1], after[i * 3 + 2]);
    free(icc);
}

/* Bright yellows and oranges (a sunflower, a sunset), almost white by their luminance: more light must not take their colour
   away at once, which drew a pale patch with a hard edge inside a petal. */
static void test_adjust_bright_colours(void) {
    enum { SIDE = 52, N = SIDE * SIDE };   /* red at its end, green and blue in steps of 5 */
    static uint16_t srgb[N * 3], in[N * 3], out[N * 3];
    static double lab[16][N * 3];
    for (int i = 0; i < N; i++) {
        srgb[i * 3] = 65535;
        srgb[i * 3 + 1] = (uint16_t)(i / SIDE * 5 * 257);
        srgb[i * 3 + 2] = (uint16_t)(i % SIDE * 5 * 257);
    }
    size_t size = 0;
    uint8_t *icc = working_icc(&size);
    selphy_transform *t = NULL;
    CHECK(selphy_working_transform_create(NULL, 0, &t) == SELPHY_OK, "to the working space");
    selphy_transform_apply_rgb16(t, srgb, in, N);
    selphy_transform_free(t);
    double edge = 0, step = 0, back = 0;
    for (int e = 0; e < 16; e++) {
        adjust16((selphy_adjustments){.exposure = e}, 50, in, out, N);
        CHECK(selphy_source_to_lab(icc, size, out, lab[e], N) == SELPHY_OK, "Lab");
        for (int i = 0; i < N; i++) {
            const double *now = lab[e] + i * 3;
            /* The next green, the same colour one step of the exposure before. */
            if (i >= SIDE) edge = fmax(edge, sqrt(pow(now[0] - now[-3 * SIDE], 2) + pow(now[1] - now[1 - 3 * SIDE], 2) + pow(now[2] - now[2 - 3 * SIDE], 2)));
            if (e == 0) continue;
            const double *was = lab[e - 1] + i * 3;
            step = fmax(step, sqrt(pow(now[0] - was[0], 2) + pow(now[1] - was[1], 2) + pow(now[2] - was[2], 2)));
            back = fmax(back, was[0] - now[0]);
        }
    }
    printf("brighter yellows and oranges: at most %.1f between neighbours, %.1f in a step\n", edge, step);
    CHECK(edge < 14, "neighbouring colours %.1f apart", edge);
    CHECK(step < 16, "one step of the exposure changes a colour by %.1f", step);
    CHECK(back < 0.05, "more light darkens a colour by %.2f L*", back);
    free(icc);
}

/* The contrast turns around the photo's own lightness: that tone hardly moves. */
static void test_adjust_contrast_pivot(void) {
    size_t size = 0;
    uint8_t *icc = working_icc(&size);
    for (int l = 40; l <= 60; l += 10) {
        const double y = pow((l + 16) / 116.0, 3.0);
        const uint16_t v = (uint16_t)lround(pow(y, 1 / 2.19921875) * 65535);
        const uint16_t in[3] = {v, v, v};
        uint16_t out[3];
        double lab[3];
        CHECK(fabs(selphy_working_mean_lightness(in, 1) - l) < 0.01, "mean lightness %d", l);
        for (int c = -100; c <= 100; c += 50) {
            adjust16((selphy_adjustments){.contrast = c}, l, in, out, 1);
            CHECK(selphy_source_to_lab(icc, size, out, lab, 1) == SELPHY_OK, "Lab");
            CHECK(fabs(lab[0] - l) < 1.5, "contrast %d around L* %d: now %.2f", c, l, lab[0]);
        }
    }
    CHECK(selphy_working_mean_lightness(NULL, 0) == 50, "no photo");
    free(icc);
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: %s <printer-profile.icc>\n", argv[0]);
        return 2;
    }
    size_t prn_n = 0;
    uint8_t *prn = read_file(argv[1], &prn_n);
    if (!prn) {
        fprintf(stderr, "cannot read %s\n", argv[1]);
        return 2;
    }
    printf("LittleCMS %d, profile %zu bytes\n", selphy_lcms_version(), prn_n);

    test_error_paths(prn, prn_n);
    test_effective_bpc(prn, prn_n);
    test_intents_are_distinct(prn, prn_n);
    test_optimised_matches_exact(prn, prn_n);
    test_closed_loop_model(prn, prn_n);
    test_ramp_monotonic(prn, prn_n);
    test_apply8_consistency(prn, prn_n);
    test_wide_gamut_source(prn, prn_n);
    test_preview_error_paths(prn, prn_n);
    test_preview_matches_model(prn, prn_n);
    test_preview_closed_loop(prn, prn_n);
    test_preview_white_and_black(prn, prn_n);
    test_preview_gamut_report_and_chunking(prn, prn_n);
    test_analysis_error_paths(prn, prn_n);
    test_analysis_white_and_midgrey(prn, prn_n);
    test_analysis_neutral_ramp(prn, prn_n);
    test_analysis_primaries_and_map(prn, prn_n);
    test_analysis_lab_outputs(prn, prn_n);
    test_check_areas(prn, prn_n);
    test_check_area_colours(prn, prn_n);
    test_printer_from_lab(prn, prn_n);
    test_chart_sample_degenerate();
    test_check_align();
    test_check_align_wide_margin();
    test_adjust_errors();
    test_adjust_directions();
    test_adjust_monotonic(prn, prn_n);
    test_adjust_contrast_pivot();
    test_adjust_pure_colours();
    test_adjust_bright_colours();

    free(prn);
    printf("%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
