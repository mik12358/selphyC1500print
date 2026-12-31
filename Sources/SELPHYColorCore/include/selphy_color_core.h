#ifndef SELPHY_COLOR_CORE_H
#define SELPHY_COLOR_CORE_H

/*
 * SELPHY colour core: portable (no macOS APIs) conversion of RGB pixel buffers
 * from a source ICC profile to the device RGB values of the Farbenwerk CP1500
 * printer profile, plus the Lab/DeltaE helpers used to evaluate the result.
 *
 * Built on the vendored LittleCMS. Image decoding/encoding is deliberately
 * outside the core: it works on pixel buffers and ICC profile bytes only, so
 * it can be developed and tested on Linux and reused unchanged by the macOS app.
 */

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    SELPHY_INTENT_PERCEPTUAL = 0,
    SELPHY_INTENT_RELATIVE_COLORIMETRIC = 1,
    SELPHY_INTENT_SATURATION = 2
} selphy_intent;

typedef enum {
    SELPHY_OK = 0,
    SELPHY_ERR_ARGUMENT = 1,
    SELPHY_ERR_SOURCE_PROFILE = 2,      /* source ICC data cannot be parsed */
    SELPHY_ERR_SOURCE_UNSUPPORTED = 3,  /* source profile is not an RGB profile */
    SELPHY_ERR_PRINTER_PROFILE = 4,     /* printer ICC data cannot be parsed */
    SELPHY_ERR_PRINTER_UNSUPPORTED = 5, /* not an RGB output profile with Lab PCS, or intent tables missing */
    SELPHY_ERR_TRANSFORM = 6,           /* transform could not be built */
    SELPHY_ERR_MEMORY = 7,
    SELPHY_ERR_DISPLAY_PROFILE = 8,     /* display ICC data cannot be parsed or is not an RGB profile */
    SELPHY_ERR_CHART_MARKS = 9,         /* fewer than four corner marks found in a chart scan */
    SELPHY_ERR_CHART_ORIENTATION = 10,  /* the large (top-left) corner mark is not clearly identified */
    SELPHY_ERR_CHART_SHAPE = 11         /* the corner marks do not form the chart's rectangle */
} selphy_status;

typedef struct {
    selphy_intent intent;
    /* Requested black point compensation. See selphy_transform_effective_bpc():
       it is forced on for perceptual/saturation with ICC v4 printer profiles. */
    int black_point_compensation;
    /* Non-zero disables LittleCMS optimisation (slow; reference quality, used by tests). */
    int exact;
} selphy_options;

typedef struct selphy_transform selphy_transform;

/* Builds source -> printer-device-RGB. A NULL source_icc with size 0 means built-in sRGB. */
selphy_status selphy_transform_create(
    const uint8_t *source_icc, size_t source_icc_size,
    const uint8_t *printer_icc, size_t printer_icc_size,
    const selphy_options *options,
    selphy_transform **out_transform);

/* Whether black point compensation is really applied (documented LittleCMS rules:
   never for absolute colorimetric; always for perceptual/saturation with a v4 printer
   profile; otherwise as requested). Lets the UI disable a toggle that has no effect. */
int selphy_transform_effective_bpc(const selphy_transform *transform);

/* Pixel buffers are packed R,G,B with no padding. In and out may not overlap. */
void selphy_transform_apply_rgb16(const selphy_transform *transform,
                                  const uint16_t *input, uint16_t *output, size_t pixel_count);

/* 8-bit convenience: expands to 16 bit, converts, rounds once at the end. */
void selphy_transform_apply_rgb8(const selphy_transform *transform,
                                 const uint8_t *input, uint8_t *output, size_t pixel_count);

void selphy_transform_free(selphy_transform *transform);

/*
 * Photo adjustments (2.3), applied to the photo before the printer conversion. Values are in the RGB
 * working space of selphy_working_profile (ProPhoto primaries, D50, gamma 2.2), wide enough for any photo:
 *   source -> selphy_working_transform_create -> adjuster -> selphy_transform_create(working profile, printer).
 * White and black stay where they are, except for a negative exposure, which darkens white like any other tone.
 */
#define SELPHY_ADJUST_MAX 100
#define SELPHY_ADJUST_EXPOSURE_MAX 15

typedef struct {
    int exposure;      /* tenths of EV, -15...15; all the others -100...100 */
    int contrast, highlights, midtones, shadows;
    int temperature;   /* positive: warmer */
    int tint;          /* positive: towards magenta; negative: towards green */
    int vibrance;
} selphy_adjustments;

typedef struct selphy_adjuster selphy_adjuster;

/* The ICC profile of the working space (always the same bytes). With icc NULL only its size is given;
   otherwise *size is the room in icc, then the size written. */
selphy_status selphy_working_profile(uint8_t *icc, size_t *size);

/* Source -> working space, relative colorimetric, without black point compensation, unapproximated.
   A NULL source_icc with size 0 means built-in sRGB. */
selphy_status selphy_working_transform_create(
    const uint8_t *source_icc, size_t source_icc_size, selphy_transform **out_transform);

/* Mean L* of a photo in the working space: the contrast turns around it. 50 for no pixels. */
double selphy_working_mean_lightness(const uint16_t *working_rgb16, size_t pixel_count);

/* Immutable once made, usable from several threads. mean_lightness: of the photo before the adjustments.
   With every value at 0 the numbers come back nearly, not exactly, the same: callers skip it then. */
selphy_status selphy_adjuster_create(const selphy_adjustments *adjustments, double mean_lightness, selphy_adjuster **out);

/* Working space -> working space, packed R,G,B. input and output may be the same buffer. */
void selphy_adjuster_apply_rgb16(const selphy_adjuster *adjuster,
                                 const uint16_t *input, uint16_t *output, size_t pixel_count);

void selphy_adjuster_free(selphy_adjuster *adjuster);

/*
 * Soft-proof preview: how device RGB values sent to the printer are expected to look,
 * shown on a display. The printer profile is used in its forward direction (A2B,
 * relative colorimetric tables: a physical appearance, independent of the rendering
 * intent used for the correction) and converted to the display profile.
 * This is a model-based simulation, not a print proof.
 */
typedef struct {
    /* 0: paper white is mapped to the display white (relative colorimetric).
       Non-zero: absolute colorimetric, the paper tint and brightness are simulated. */
    int simulate_paper_white;
    /* 0 shows the printer's real black level; non-zero stretches it to the display black.
       Ignored when simulate_paper_white is set. */
    int black_point_compensation;
} selphy_preview_options;

typedef struct selphy_preview selphy_preview;

/* A NULL display_icc with size 0 means built-in sRGB. */
selphy_status selphy_preview_create(
    const uint8_t *printer_icc, size_t printer_icc_size,
    const uint8_t *display_icc, size_t display_icc_size,
    const selphy_preview_options *options,
    selphy_preview **out_preview);

/* device_rgb: packed R,G,B 8-bit values as sent to the printer; display_rgb: packed R,G,B
   in the display profile. If out_of_gamut_pixels is not NULL it receives the number of pixels
   whose colour lies outside the display gamut and was therefore clipped (a float evaluation of
   the same chain; best effort for display profiles that clip in float). */
void selphy_preview_apply_rgb8(const selphy_preview *preview,
                               const uint8_t *device_rgb, uint8_t *display_rgb, size_t pixel_count,
                               size_t *out_of_gamut_pixels);

void selphy_preview_free(selphy_preview *preview);

/* Predicted appearance of device RGB sent to the printer: printer A2B table -> Lab (D50).
   rgb16 is packed R,G,B; lab_out receives L,a,b per pixel. */
selphy_status selphy_printer_predict_lab(
    const uint8_t *printer_icc, size_t printer_icc_size,
    selphy_intent intent,
    const uint16_t *rgb16, double *lab_out, size_t pixel_count);

/* Device RGB that prints a colour given as Lab (D50, relative to the paper white): printer B2A table,
   relative colorimetric, no BPC. Colours out of the printer's reach come out as the nearest one the
   profile gives; selphy_printer_predict_lab says which. rgb16_out receives R,G,B per colour. */
selphy_status selphy_printer_from_lab(
    const uint8_t *printer_icc, size_t printer_icc_size,
    const double *lab, uint16_t *rgb16_out, size_t count);

/* Intended appearance of source RGB: source profile -> Lab (D50), relative colorimetric, no BPC. */
selphy_status selphy_source_to_lab(
    const uint8_t *source_icc, size_t source_icc_size,
    const uint16_t *rgb16, double *lab_out, size_t pixel_count);

/* CIEDE2000 between two Lab triples. */
double selphy_delta_e2000(const double lab1[3], const double lab2[3]);

/*
 * Per-photo checks. Compares, pixel by pixel, the appearance the photo should have (its sRGB
 * numbers read as sRGB, relative colorimetric, no BPC) with the appearance the printer is
 * predicted to produce for the corrected device values (printer A2B, relative colorimetric).
 * It is a model estimate, not a measurement of a print. With perceptual rendering or BPC the
 * differences include the intended tone compression.
 */
#define SELPHY_DE_NOT_REPRODUCIBLE 3.0   /* dE00 above which a pixel counts as not reproduced */
#define SELPHY_NEUTRAL_CHROMA 3.0        /* intended C* below which a pixel counts as neutral */
#define SELPHY_NEUTRAL_IMAGE_SHARE 0.9   /* neutral pixel share from which a photo counts as black and white */

typedef struct {
    double mean_de, p95_de, max_de;      /* dE00 between intended and predicted appearance */
    double share_not_reproducible;       /* share of pixels with dE00 > SELPHY_DE_NOT_REPRODUCIBLE */
    double darkest_tone_l;               /* predicted L* of the corrected source black: the darkest tone the print reproduces */
    double share_below_darkest_tone;     /* share of pixels whose intended L* is below that (merged or compressed shadows) */
    double neutral_share;                /* share of pixels with intended C* < SELPHY_NEUTRAL_CHROMA */
    double neutral_p95_chroma;           /* predicted C*, 95th percentile over neutral pixels that are
                                            at least 3 L* above the darkest tone; -1 if there are none */
} selphy_photo_stats;

/* srgb_rgb8 and device_rgb8: packed R,G,B, pixel_count pixels each, same pixel order.
   corrected_black_rgb8: the device values the same correction produces for source black (0,0,0);
   its predicted lightness is the darkest tone the print can reproduce (the device black itself is
   darker but strongly tinted, and the correction does not use it).
   de_map (optional, may be NULL) receives dE00 per pixel. */
selphy_status selphy_analyze_photo(
    const uint8_t *printer_icc, size_t printer_icc_size,
    const uint8_t *srgb_rgb8, const uint8_t *device_rgb8, size_t pixel_count,
    const uint8_t corrected_black_rgb8[3],
    float *de_map, selphy_photo_stats *out_stats);

/* As selphy_analyze_photo, and also returns the two CIELab values (D50, L*, a*, b*; three floats
   per pixel) the deviations are computed from: intended_lab = the source read as sRGB,
   predicted_lab = the printer's A2B model of the device values. Each of de_map, intended_lab and
   predicted_lab is optional (NULL). Saves a second Lab pass and keeps the per-pixel values
   exactly consistent with the dE00 map and the statistics. */
selphy_status selphy_analyze_photo_lab(
    const uint8_t *printer_icc, size_t printer_icc_size,
    const uint8_t *srgb_rgb8, const uint8_t *device_rgb8, size_t pixel_count,
    const uint8_t corrected_black_rgb8[3],
    float *de_map, float *intended_lab, float *predicted_lab,
    selphy_photo_stats *out_stats);

/* ---- Scans of the validation chart (port of validation/analyze_scan.py) ---------------
   The algorithms match the Python reference step by step, so the two give the same numbers on
   the same scan (checked by validation/tests). Scan pixels are interleaved 16-bit RGB. */

typedef struct { double x, y; } selphy_point;

/* Homography (row-major 3x3, h[8] = 1) mapping the four src points onto the four dst points. */
selphy_status selphy_homography4(const selphy_point src[4], const selphy_point dst[4], double h[9]);

/* Applies a homography to a point. */
selphy_point selphy_homography_apply(const double h[9], selphy_point p);

/* Finds the four corner marks of the chart: dark (L* < 35 through the scanner profile; NULL
   = sRGB), square, filled blobs on a reduced copy (block mean to about 1400 px); the four that
   span the largest quadrilateral, ordered clockwise from the large top-left mark. Checks that the
   large mark is 1.5 to 3.2 times the area of the others and that the width/height ratio of the
   marks is within 4% of chart_aspect (distance tl-tr / distance tl-bl on the chart).
   out_marks: centres in scan pixels, order top-left, top-right, bottom-right, bottom-left. */
selphy_status selphy_chart_find_marks(
    const uint16_t *rgb16, size_t width, size_t height,
    const uint8_t *scanner_icc, size_t scanner_icc_size,
    double chart_aspect, selphy_point out_marks[4]);

/* For each chart rectangle (x, y, w, h in chart pixels, four doubles per rectangle) samples a
   grid x grid lattice over the central `inner` fraction, maps it to the scan with h_chart_to_scan,
   rounds to the nearest pixel (ties to even), clamps to the scan and returns the per-channel
   median (16-bit; the mean of the two middle values, truncated, for an even count). */
selphy_status selphy_chart_sample(
    const uint16_t *rgb16, size_t width, size_t height,
    const double h_chart_to_scan[9], const double *rects, size_t rect_count,
    double inner, unsigned grid, uint16_t *out_rgb16);

/* ---- A printed sheet checked with the scanner --------------------------------------------
   The user's own photos instead of the test chart: even areas are chosen on the sheet sent to the
   printer, the scan is lined up with that sheet on the picture itself (there are no corner marks),
   and the areas are read with selphy_chart_sample. */

typedef struct {
    int x, y, size;      /* a square of the sheet, in its pixels */
    double lab[3];       /* the predicted print of its colour, the mean of the inner 60% that is read in the scan */
    double spread;       /* standard deviation inside it, largest of the three channels, 0...255 */
} selphy_check_area;

#define SELPHY_CHECK_MAX_AREAS 32

/* Chooses up to max_areas even squares of `size` pixels (or 0.7 and 0.5 of it, for colours that no
   larger one shows evenly), at least `edge` pixels from the borders of
   the sheet, not overlapping, as different as possible from each other in colour: an even grey and an
   even skin-like tone first, when there are any, then always the one furthest in dE00 from those chosen
   (the place decides only between colours alike). Bare paper (all channels 253 or more) is left out, and at most two areas are darker than L* 25.
   out_areas has room for max_areas (at most SELPHY_CHECK_MAX_AREAS); out_count may come out 0: a
   photo with no even area is no error. sheet_rgb8: packed R,G,B as sent to the printer.
   out_white: the square of bare paper of white_size pixels furthest from the borders (at least
   white_edge from them); its size is 0 when there is none. */
selphy_status selphy_check_choose_areas(
    const uint8_t *printer_icc, size_t printer_icc_size,
    const uint8_t *sheet_rgb8, size_t width, size_t height,
    int size, int edge, int max_areas, int white_size, int white_edge,
    selphy_check_area *out_areas, int *out_count, selphy_check_area *out_white);

/* Finds the printed sheet in a scan: any of the four orientations, tilted by a few degrees, anywhere
   in the scan and at any resolution, as long as it takes up at least about a third of it. initial (may
   be NULL): the corners of the sheet marked by hand in the scan (top-left, top-right, bottom-right,
   bottom-left, scan pixels); the search then starts and stays there.
   out_h: from sheet pixels to scan pixels, for selphy_chart_sample. out_match: how much of the scan's
   light and dark the sheet explains there, 0...1 (a correlation), on the whole sheet and on what is printed
   alone (white margins match those of any other photo), whichever is lower; the caller decides below which value
   the scan is not this sheet (see SELPHY_CHECK_MATCH). */
#define SELPHY_CHECK_MATCH 0.9
selphy_status selphy_check_align(
    const uint8_t *sheet_rgb8, size_t width, size_t height,
    const uint16_t *scan_rgb16, size_t scan_width, size_t scan_height,
    const selphy_point *initial, double out_h[9], double *out_match);

const char *selphy_status_message(selphy_status status);

/* Encoded version of the linked LittleCMS (e.g. 2200 for 2.20). */
int selphy_lcms_version(void);

#ifdef __cplusplus
}
#endif

#endif
