/* A printed sheet checked with the scanner: even areas chosen on the sheet, and the sheet found in
   the scan on the picture itself (selphy_color_core.h says what each function promises). */
#include "selphy_color_core.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

/* ---- Even areas ------------------------------------------------------------------------ */

#define STEP 6              /* a candidate every so many pixels */
#define MAX_SPREAD 12.0     /* above this standard deviation (0...255) an area is not even */
#define DARK_L 25.0         /* below, a flatbed hardly tells tones apart */
#define MAX_DARK 2
#define PAPER 253           /* every channel from here up: bare paper */

#define PLACE 4.0           /* dE00 the width of the sheet is worth when areas are told apart */
#define EVENNESS 0.35       /* dE00 a unit of spread costs */
#define SMALLER 2.0         /* dE00 each smaller size costs: small areas only for colours found nowhere else */
#define SIZES 3             /* the size asked for, then 0.7 and 0.5 of it */
#define INNER 0.6           /* the part of an area that is read in the scan (selphy_chart_sample) */

typedef struct { int x, y, size; double spread; } spot;

/* What the first areas are looked for. */
enum { SEED_GREY, SEED_SKIN, SEED_NONE, SEED_ANY };

/* How well a colour suits a first area; -1e30: not at all. Skin is told by its colour alone (the hue and
   chroma of skin of every tone), so wood or sand may be taken for it. */
static double seed_score(int seed, const double lab[3], double spread) {
    double chroma = sqrt(lab[1] * lab[1] + lab[2] * lab[2]), hue = atan2(lab[2], lab[1]) * 180 / 3.14159265358979;
    switch (seed) {
    case SEED_GREY:
        if (chroma > 5 || lab[0] < 35 || lab[0] > 88) return -1e30;
        return -spread - 0.5 * chroma - 0.03 * fabs(lab[0] - 60);
    case SEED_SKIN:
        if (chroma < 14 || chroma > 40 || hue < 38 || hue > 75 || lab[0] < 30 || lab[0] > 85) return -1e30;
        return -spread - 0.2 * fabs(hue - 56);
    default:
        return -spread - 0.03 * fabs(lab[0] - 60);
    }
}

/* Sums over rectangles, per channel: the values and their squares. (w + 1) x (h + 1) x 6. */
static double *channel_sums(const uint8_t *rgb, size_t w, size_t h) {
    size_t stride = (w + 1) * 6;
    double *sums = calloc((h + 1) * stride, sizeof *sums);
    if (sums == NULL) return NULL;
    for (size_t y = 0; y < h; y++) {
        double row[6] = { 0 };
        for (size_t x = 0; x < w; x++) {
            for (int c = 0; c < 3; c++) {
                double v = rgb[(y * w + x) * 3 + c];
                row[c] += v;
                row[c + 3] += v * v;
            }
            for (int k = 0; k < 6; k++) sums[(y + 1) * stride + (x + 1) * 6 + k] = sums[y * stride + (x + 1) * 6 + k] + row[k];
        }
    }
    return sums;
}

static void square_statistics(const double *sums, size_t w, int x, int y, int size, double mean[3], double *spread) {
    size_t stride = (w + 1) * 6;
    const double *a = sums + (size_t)y * stride + (size_t)x * 6, *b = a + (size_t)size * 6;
    const double *c = a + (size_t)size * stride, *d = c + (size_t)size * 6;
    double n = (double)size * size;
    *spread = 0;
    for (int k = 0; k < 3; k++) {
        mean[k] = (d[k] - b[k] - c[k] + a[k]) / n;
        double variance = (d[k + 3] - b[k + 3] - c[k + 3] + a[k + 3]) / n - mean[k] * mean[k];
        double s = variance > 0 ? sqrt(variance) : 0;
        if (s > *spread) *spread = s;
    }
}

selphy_status selphy_check_choose_areas(
    const uint8_t *printer_icc, size_t printer_icc_size,
    const uint8_t *rgb, size_t width, size_t height,
    int size, int edge, int max_areas, int white_size, int white_edge,
    selphy_check_area *out, int *out_count, selphy_check_area *out_white) {
    if (printer_icc == NULL || rgb == NULL || out == NULL || out_count == NULL || out_white == NULL || width == 0 || height == 0
        || width > 20000 || height > 20000 || size < 4 || edge < 0 || max_areas < 1 || max_areas > SELPHY_CHECK_MAX_AREAS
        || white_size < 4 || white_edge < 0) return SELPHY_ERR_ARGUMENT;
    *out_count = 0;
    memset(out_white, 0, sizeof *out_white);
    int w = (int)width, h = (int)height;
    selphy_status status = SELPHY_ERR_MEMORY;
    size_t capacity = (size_t)(w / STEP + 1) * (size_t)(h / STEP + 1) * SIZES, count = 0;
    double *sums = channel_sums(rgb, width, height);
    spot *spots = malloc(capacity * sizeof *spots);
    uint16_t *means = malloc(capacity * 3 * sizeof *means);
    double *lab = malloc(capacity * 3 * sizeof *lab);
    double *nearest = malloc(capacity * sizeof *nearest);
    if (sums == NULL || spots == NULL || means == NULL || lab == NULL || nearest == NULL) goto done;

    int best_margin = -1;
    for (int y = white_edge; y + white_size + white_edge <= h; y += 2) {
        for (int x = white_edge; x + white_size + white_edge <= w; x += 2) {
            int margin = x, right = w - x - white_size, bottom = h - y - white_size;
            if (y < margin) margin = y;
            if (right < margin) margin = right;
            if (bottom < margin) margin = bottom;
            if (margin <= best_margin) continue;
            double mean[3], spread;
            square_statistics(sums, width, x, y, white_size, mean, &spread);
            if (mean[0] < PAPER || mean[1] < PAPER || mean[2] < PAPER || spread > 1) continue;
            best_margin = margin;
            out_white->x = x; out_white->y = y; out_white->size = white_size; out_white->spread = spread;
            out_white->lab[0] = 100;
        }
    }

    for (int k = 0; k < SIZES; k++) {
        const double part[SIZES] = { 1, 0.7, 0.5 };
        int side = (int)(size * part[k] + 0.5), inside = (int)(side * INNER + 0.5), offset = (side - inside) / 2;
        if (side < 4 || inside < 1) break;
        for (int y = edge; y + side + edge <= h; y += STEP) {
            for (int x = edge; x + side + edge <= w; x += STEP) {
                double mean[3], spread, ignored;
                square_statistics(sums, width, x, y, side, mean, &spread);
                /* In the dark the same spread is a larger difference to the eye. */
                double light = (mean[0] + mean[1] + mean[2]) / 3 / 110;
                if (spread > MAX_SPREAD * (light > 1 ? 1 : light < 0.35 ? 0.35 : light) || (mean[0] >= PAPER && mean[1] >= PAPER && mean[2] >= PAPER)) continue;
                /* Even all over, with the colour of the part that will be read. */
                square_statistics(sums, width, x + offset, y + offset, inside, mean, &ignored);
                spot s = { x, y, side, spread };
                spots[count] = s;
                for (int c = 0; c < 3; c++) means[count * 3 + c] = (uint16_t)(mean[c] * 257 + 0.5);
                count++;
            }
        }
    }
    if (count == 0) { status = SELPHY_OK; goto done; }
    status = selphy_printer_predict_lab(printer_icc, printer_icc_size, SELPHY_INTENT_RELATIVE_COLORIMETRIC, means, lab, count);
    if (status != SELPHY_OK) goto done;

    /* First an even grey and an even skin tone, when the sheet has them: errors show there most. Then
       each next one is the furthest in colour (dE00) from those chosen. The place counts little, so that
       it decides only between colours alike: the width of the sheet is worth PLACE units. */
    for (size_t i = 0; i < count; i++) nearest[i] = 1e30;
    int dark = 0, chosen = 0;
    for (int seed = SEED_GREY; chosen < max_areas; seed = seed < SEED_NONE ? seed + 1 : SEED_NONE) {
        size_t pick = 0;
        double best = -1e30;
        int found = 0;
        if (seed == SEED_NONE && chosen == 0) seed = SEED_ANY;
        for (size_t i = 0; i < count; i++) {
            if (nearest[i] < 0 || (lab[i * 3] < DARK_L && dark >= MAX_DARK)) continue;
            double smaller = spots[i].size == size ? 0 : spots[i].size * 10 > size * 6 ? SMALLER : 2 * SMALLER;
            double score = seed == SEED_NONE ? nearest[i] - EVENNESS * spots[i].spread : seed_score(seed, lab + i * 3, spots[i].spread);
            score -= smaller;
            if (score > best) { found = 1; best = score; pick = i; }
        }
        if (!found) {
            if (seed == SEED_NONE || seed == SEED_ANY) break;
            continue;
        }
        selphy_check_area a = { spots[pick].x, spots[pick].y, spots[pick].size, { lab[pick * 3], lab[pick * 3 + 1], lab[pick * 3 + 2] }, spots[pick].spread };
        out[chosen++] = a;
        if (a.lab[0] < DARK_L) dark++;
        for (size_t i = 0; i < count; i++) {
            if (nearest[i] < 0) continue;
            double reach = (spots[i].size + a.size) / 2.0;
            double dx = spots[i].x + spots[i].size / 2.0 - a.x - a.size / 2.0, dy = spots[i].y + spots[i].size / 2.0 - a.y - a.size / 2.0;
            if (fabs(dx) < reach + 4 && fabs(dy) < reach + 4) { nearest[i] = -1; continue; }   /* overlaps */
            double d = selphy_delta_e2000(lab + i * 3, a.lab) + PLACE * sqrt(dx * dx + dy * dy) / (double)width;
            if (d < nearest[i]) nearest[i] = d;
        }
    }
    *out_count = chosen;

done:
    free(sums);
    free(spots);
    free(means);
    free(lab);
    free(nearest);
    return status;
}

/* ---- The sheet found in the scan --------------------------------------------------------- */

/* One channel of light, with its sums over rectangles: the mean of a box costs four reads. */
typedef struct { int w, h; double *sums; } plane;

/* The mean of the box of half-side r around (x, y), in pixels with their centres at .5; 0 outside. */
static int box_mean(const plane *p, double x, double y, double r, double *out) {
    if (!(x >= 0) || !(y >= 0) || x > p->w || y > p->h) return 0;
    double e[4] = { x - r, x + r, y - r, y + r };
    for (int i = 0; i < 4; i++) {
        double limit = i < 2 ? p->w : p->h;
        if (e[i] < 0) e[i] = 0;
        if (e[i] > limit) e[i] = limit;
    }
    double area = (e[1] - e[0]) * (e[3] - e[2]);
    if (!(area > 0)) return 0;
    double corner[4];
    size_t stride = (size_t)p->w + 1;
    for (int k = 0; k < 4; k++) {
        double cx = e[k & 1], cy = e[2 + (k >> 1)];
        int ix = (int)cx, iy = (int)cy;
        if (ix >= p->w) ix = p->w - 1;
        if (iy >= p->h) iy = p->h - 1;
        double fx = cx - ix, fy = cy - iy;
        const double *s = p->sums + (size_t)iy * stride + (size_t)ix;
        corner[k] = (s[0] * (1 - fx) + s[1] * fx) * (1 - fy) + (s[stride] * (1 - fx) + s[stride + 1] * fx) * fy;
    }
    *out = (corner[3] - corner[2] - corner[1] + corner[0]) / area;
    return 1;
}

/* The light of an RGB picture (8 or 16 bits), reduced by whole blocks, with its sums. */
static int make_plane(plane *p, const uint8_t *rgb8, const uint16_t *rgb16, size_t width, size_t height, size_t factor) {
    p->w = (int)(width / factor);
    p->h = (int)(height / factor);
    if (p->w < 1 || p->h < 1) return 0;
    size_t stride = (size_t)p->w + 1;
    p->sums = calloc(stride * ((size_t)p->h + 1), sizeof *p->sums);
    if (p->sums == NULL) return 0;
    for (int y = 0; y < p->h; y++) {
        double row = 0;
        for (int x = 0; x < p->w; x++) {
            double sum = 0;
            for (size_t dy = 0; dy < factor; dy++) {
                size_t start = (((size_t)y * factor + dy) * width + (size_t)x * factor) * 3;
                for (size_t i = start; i < start + factor * 3; i += 3) {
                    sum += rgb8 ? 0.30 * rgb8[i] + 0.59 * rgb8[i + 1] + 0.11 * rgb8[i + 2]
                                : (0.30 * rgb16[i] + 0.59 * rgb16[i + 1] + 0.11 * rgb16[i + 2]) / 257;
                }
            }
            row += sum / (double)(factor * factor);
            p->sums[((size_t)y + 1) * stride + (size_t)x + 1] = p->sums[(size_t)y * stride + (size_t)x + 1] + row;
        }
    }
    return 1;
}

/* The sheet looked at through a grid of boxes. The outer 3% is left out: a borderless print loses
   up to a millimetre there, and the paper ends. */
typedef struct { int n; double box; double *x, *y, *v; } grid;

static int make_grid(grid *g, const plane *sheet, double spacing) {
    double left = sheet->w * 0.03, top = sheet->h * 0.03;
    int nx = (int)((sheet->w - 2 * left) / spacing), ny = (int)((sheet->h - 2 * top) / spacing);
    if (nx < 4) nx = 4;
    if (ny < 4) ny = 4;
    double dx = (sheet->w - 2 * left) / nx, dy = (sheet->h - 2 * top) / ny;
    g->n = nx * ny;
    g->box = (dx + dy) / 4;
    g->x = malloc((size_t)g->n * 3 * sizeof *g->x);
    if (g->x == NULL) return 0;
    g->y = g->x + g->n;
    g->v = g->y + g->n;
    for (int j = 0; j < ny; j++) {
        for (int i = 0; i < nx; i++) {
            int k = j * nx + i;
            g->x[k] = left + (i + 0.5) * dx;
            g->y[k] = top + (j + 0.5) * dy;
            if (!box_mean(sheet, g->x[k], g->y[k], g->box, &g->v[k])) g->v[k] = 0;
        }
    }
    return 1;
}

/* Sheet to scan: u = a[0] x + a[1] y + a[2], v = a[3] x + a[4] y + a[5]. */
typedef struct { double a[6]; double match; } placement;

static double scale_of(const double a[6]) { return sqrt(fabs(a[0] * a[4] - a[1] * a[3])); }

/* The correlation from its sums; -1 when there is nothing to line up on. */
static double correlation_of(double n, double st, double ss, double stt, double sss, double sts) {
    double vt = stt - st * st / n, vs = sss - ss * ss / n;
    if (!(vt > n * 0.5) || !(vs > n * 0.5)) return -1;
    return (sts - st * ss / n) / sqrt(vt * vs);
}

/* The correlation of the sheet with the scan under a placement; -1 when too much lies outside. */
static double correlation(const grid *g, const plane *scan, const double a[6]) {
    double r = g->box * scale_of(a);
    double n = 0, st = 0, ss = 0, stt = 0, sss = 0, sts = 0;
    int outside = 0;
    for (int k = 0; k < g->n; k++) {
        double s, t = g->v[k];
        if (!box_mean(scan, a[0] * g->x[k] + a[1] * g->y[k] + a[2], a[3] * g->x[k] + a[4] * g->y[k] + a[5], r, &s)) {
            if (++outside > g->n / 12) return -1;
            continue;
        }
        n++; st += t; ss += s; stt += t * t; sss += s * s; sts += t * s;
    }
    return correlation_of(n, st, ss, stt, sss, sts);
}

/* The same for the wide search, which asks it hundreds of thousands of times: with one turn and
   scale the boxes keep their places relative to each other (dx, dy), and corners at whole pixels
   are near enough. (u, v): where the middle of the sheet falls. */
static double quick_correlation(const grid *g, const plane *scan, const int *dx, const int *dy, int side, int u, int v) {
    double n = 0, st = 0, ss = 0, stt = 0, sss = 0, sts = 0;
    int outside = 0, allowed = g->n / 12;
    size_t stride = (size_t)scan->w + 1;
    for (int k = 0; k < g->n; k++) {
        int x0 = u + dx[k], y0 = v + dy[k], x1 = x0 + side, y1 = y0 + side;
        if (x0 < 0) x0 = 0;
        if (y0 < 0) y0 = 0;
        if (x1 > scan->w) x1 = scan->w;
        if (y1 > scan->h) y1 = scan->h;
        if (2 * (x1 - x0) <= side || 2 * (y1 - y0) <= side) {      /* its centre is outside */
            if (++outside > allowed) return -1;
            continue;
        }
        const double *top = scan->sums + (size_t)y0 * stride, *bottom = scan->sums + (size_t)y1 * stride;
        double s = (bottom[x1] - bottom[x0] - top[x1] + top[x0]) / ((double)(x1 - x0) * (y1 - y0)), t = g->v[k];
        n++; st += t; ss += s; stt += t * t; sss += s * s; sts += t * s;
    }
    return correlation_of(n, st, ss, stt, sss, sts);
}

#define PARAMS 10
/* Solves the symmetric system m x = b in place (Gaussian elimination with pivoting). */
static int solve(double m[PARAMS][PARAMS + 1]) {
    for (int c = 0; c < PARAMS; c++) {
        int pivot = c;
        for (int r = c + 1; r < PARAMS; r++) if (fabs(m[r][c]) > fabs(m[pivot][c])) pivot = r;
        if (fabs(m[pivot][c]) < 1e-12) return 0;
        if (pivot != c) {
            for (int k = 0; k <= PARAMS; k++) { double t = m[c][k]; m[c][k] = m[pivot][k]; m[pivot][k] = t; }
        }
        for (int r = 0; r < PARAMS; r++) {
            if (r == c) continue;
            double f = m[r][c] / m[c][c];
            for (int k = c; k <= PARAMS; k++) m[r][k] -= f * m[c][k];
        }
    }
    for (int r = 0; r < PARAMS; r++) m[r][PARAMS] /= m[r][r];
    return 1;
}

/* Moves the placement to where the scan, with a smooth curve from the sheet's tones to its own (a
   cubic: the scanner and the paper have their own), differs least from the sheet (Gauss-Newton).
   Returns the correlation with that curve (0 when it cannot be computed). */
static double refine(const grid *g, const plane *scan, double a[6], int rounds) {
    double cx = 0, cy = 0, unit = 0, result = 0;
    for (int k = 0; k < g->n; k++) { cx += g->x[k] / g->n; cy += g->y[k] / g->n; }
    for (int k = 0; k < g->n; k++) {
        double d = hypot(g->x[k] - cx, g->y[k] - cy);
        if (d > unit) unit = d;
    }
    double tone[4] = { 0, 1, 0, 0 };
    for (int round = 0; round <= rounds; round++) {
        double m[PARAMS][PARAMS + 1];
        memset(m, 0, sizeof m);
        double r = g->box * scale_of(a), n = 0, ss = 0, sss = 0, error = 0;
        for (int k = 0; k < g->n; k++) {
            double x = g->x[k], y = g->y[k];
            double u = a[0] * x + a[1] * y + a[2], v = a[3] * x + a[4] * y + a[5];
            double s, s0, s1, s2, s3, d = r > 1 ? r : 1;
            if (!box_mean(scan, u, v, r, &s) || !box_mean(scan, u - d, v, r, &s0) || !box_mean(scan, u + d, v, r, &s1)
                || !box_mean(scan, u, v - d, r, &s2) || !box_mean(scan, u, v + d, r, &s3)) continue;
            double gu = (s1 - s0) / (2 * d), gv = (s3 - s2) / (2 * d);
            double t = g->v[k] / 255, px = (x - cx) / unit, py = (y - cy) / unit;
            /* s + gu du + gv dv = tone(t): linear in the six moves and the four tone terms. */
            double row[PARAMS] = { gu * px, gu * py, gu, gv * px, gv * py, gv, -1, -t, -t * t, -t * t * t };
            for (int i = 0; i < PARAMS; i++) {
                for (int j = i; j < PARAMS; j++) m[i][j] += row[i] * row[j];
                m[i][PARAMS] -= row[i] * s;
            }
            double e = s - (tone[0] + t * (tone[1] + t * (tone[2] + t * tone[3])));
            n++; ss += s; sss += s * s; error += e * e;
        }
        if (n < g->n * 0.9) return 0;
        double variance = sss - ss * ss / n;
        if (!(variance > n * 0.5)) return 0;
        /* The first round has no tone curve yet: its error says nothing. */
        if (round > 0) result = error < variance ? sqrt(1 - error / variance) : 0;
        if (round == rounds) break;
        for (int i = 0; i < PARAMS; i++) {
            m[i][i] += 1e-9 + m[i][i] * 1e-6;
            for (int j = 0; j < i; j++) m[i][j] = m[j][i];
        }
        if (!solve(m)) return 0;
        double p[PARAMS];
        for (int i = 0; i < PARAMS; i++) p[i] = m[i][PARAMS];
        /* No step further than two boxes: the slopes hold no further than that. */
        double step = hypot(p[2], p[5]) + hypot(hypot(p[0], p[1]), hypot(p[3], p[4])), limit = 4 * r + 2;
        double k = step > limit ? limit / step : 1;
        for (int i = 0; i < 2; i++) {
            double *row = a + 3 * i, *q = p + 3 * i;
            row[0] += k * q[0] / unit;
            row[1] += k * q[1] / unit;
            row[2] += k * (q[2] - (q[0] * cx + q[1] * cy) / unit);
        }
        memcpy(tone, p + 6, sizeof tone);
    }
    return result;
}

#define BARE 250            /* every channel from here up: paper around the photo, or as white as that */

/* The bare paper of the sheet as a plane: 255 where there is some, 0 where something is printed. */
static int make_bare(plane *p, const uint8_t *rgb, size_t width, size_t height) {
    uint8_t *mask = malloc(width * height * 3);
    if (mask == NULL) return 0;
    for (size_t i = 0; i < width * height; i++) {
        const uint8_t *q = rgb + i * 3;
        memset(mask + i * 3, q[0] >= BARE && q[1] >= BARE && q[2] >= BARE ? 255 : 0, 3);
    }
    int made = make_plane(p, mask, NULL, width, height, 1);
    free(mask);
    return made;
}

/* How well what is printed, by itself, matches the scan under a placement (0...1, as `refine` tells it).
   With a wide margin the white around a photo is enough to line it up with any other photo of its shape: here
   only the boxes clear of bare paper count. -1: too little is printed, or too evenly, to tell. */
static double printed_match(const grid *g, const plane *bare, const plane *scan, const double a[6]) {
    double m[PARAMS][PARAMS + 1], r = g->box * scale_of(a);
    double n = 0, ss = 0, sss = 0, st = 0, stt = 0;
    memset(m, 0, sizeof m);
    for (int k = 0; k < g->n; k++) {
        double s, white, t = g->v[k] / 255;
        if (!box_mean(bare, g->x[k], g->y[k], g->box * 1.5, &white) || white > 0.5) continue;
        if (!box_mean(scan, a[0] * g->x[k] + a[1] * g->y[k] + a[2], a[3] * g->x[k] + a[4] * g->y[k] + a[5], r, &s)) continue;
        double row[4] = { 1, t, t * t, t * t * t };
        for (int i = 0; i < 4; i++) {
            for (int j = 0; j < 4; j++) m[i][j] += row[i] * row[j];
            m[i][PARAMS] += row[i] * s;
        }
        n++; ss += s; sss += s * s; st += g->v[k]; stt += g->v[k] * g->v[k];
    }
    if (n < 40 || stt - st * st / n < n * 16) return -1;      /* a standard deviation of 4 out of 255 */
    double variance = sss - ss * ss / n, explained = 0;
    if (!(variance > n * 0.5)) return 0;
    double right[4];
    for (int i = 0; i < 4; i++) { right[i] = m[i][PARAMS]; m[i][i] += 1e-9 + m[i][i] * 1e-9; }
    for (int i = 4; i < PARAMS; i++) m[i][i] = 1;             /* the unknowns not used here */
    if (!solve(m)) return 0;
    for (int i = 0; i < 4; i++) explained += m[i][PARAMS] * right[i];
    explained -= ss * ss / n;
    return explained > 0 ? sqrt(explained < variance ? explained / variance : 1) : 0;
}

/* Whether a placement still is a sheet of paper lying on the glass: its sides in proportion to within
   4% and square to within 2 degrees. */
static int is_plausible(const double a[6]) {
    double sx = hypot(a[0], a[3]), sy = hypot(a[1], a[4]);
    if (!(sx > 0) || !(sy > 0) || !(a[0] * a[4] - a[1] * a[3] > 0)) return 0;
    double ratio = sx / sy, skew = fabs(a[0] * a[1] + a[3] * a[4]) / (sx * sy);
    return ratio > 0.96 && ratio < 1.04 && skew < 0.035;
}

#define KEPT 12

/* Keeps the best placements, one for each neighbourhood. */
static void keep(placement best[KEPT], int *count, const placement *p, double cx, double cy, double near) {
    for (int i = 0; i < *count; i++) {
        const double *a = best[i].a, *b = p->a;
        double du = (a[0] - b[0]) * cx + (a[1] - b[1]) * cy + a[2] - b[2], dv = (a[3] - b[3]) * cx + (a[4] - b[4]) * cy + a[5] - b[5];
        double turn = (a[0] * b[0] + a[3] * b[3]) / (hypot(a[0], a[3]) * hypot(b[0], b[3]));
        if (hypot(du, dv) < near && turn > 0.9 && fabs(log(scale_of(a) / scale_of(b))) < 0.12) {
            if (p->match > best[i].match) best[i] = *p;
            return;
        }
    }
    if (*count < KEPT) { best[(*count)++] = *p; return; }
    int worst = 0;
    for (int i = 1; i < KEPT; i++) if (best[i].match < best[worst].match) worst = i;
    if (p->match > best[worst].match) best[worst] = *p;
}

selphy_status selphy_check_align(
    const uint8_t *sheet_rgb8, size_t width, size_t height,
    const uint16_t *scan_rgb16, size_t scan_width, size_t scan_height,
    const selphy_point *initial, double out_h[9], double *out_match) {
    if (sheet_rgb8 == NULL || scan_rgb16 == NULL || out_h == NULL || out_match == NULL
        || width < 32 || height < 32 || scan_width < 32 || scan_height < 32
        || width > 20000 || height > 20000 || scan_width > 60000 || scan_height > 60000) return SELPHY_ERR_ARGUMENT;
    const double pi = 3.14159265358979323846;
    size_t longest = scan_width > scan_height ? scan_width : scan_height, factor = (longest + 1799) / 1800;
    plane sheet = { 0, 0, NULL }, scan = { 0, 0, NULL }, bare = { 0, 0, NULL };
    grid coarse = { 0, 0, NULL, NULL, NULL }, middle = coarse, fine = coarse;
    int *dx = NULL, *dy = NULL;
    selphy_status status = SELPHY_ERR_MEMORY;
    double longSide = width > height ? (double)width : (double)height;
    if (!make_plane(&sheet, sheet_rgb8, NULL, width, height, 1) || !make_bare(&bare, sheet_rgb8, width, height) || !make_plane(&scan, NULL, scan_rgb16, scan_width, scan_height, factor)
        || !make_grid(&coarse, &sheet, longSide / 32) || !make_grid(&middle, &sheet, longSide / 70)
        || !make_grid(&fine, &sheet, longSide / 190)) goto done;
    dx = malloc((size_t)coarse.n * 2 * sizeof *dx);
    if (dx == NULL) goto done;
    dy = dx + coarse.n;
    status = SELPHY_OK;

    placement best[KEPT];
    int count = 0;
    double cx = sheet.w / 2.0, cy = sheet.h / 2.0;
    if (initial != NULL) {
        /* The placement nearest to the four corners: the mean of the opposite sides. */
        double u[4], v[4];
        for (int i = 0; i < 4; i++) { u[i] = initial[i].x / (double)factor; v[i] = initial[i].y / (double)factor; }
        placement p;
        p.a[0] = (u[1] - u[0] + u[2] - u[3]) / 2 / sheet.w;
        p.a[1] = (u[3] - u[0] + u[2] - u[1]) / 2 / sheet.h;
        p.a[3] = (v[1] - v[0] + v[2] - v[3]) / 2 / sheet.w;
        p.a[4] = (v[3] - v[0] + v[2] - v[1]) / 2 / sheet.h;
        p.a[2] = (u[0] + u[1] + u[2] + u[3]) / 4 - p.a[0] * cx - p.a[1] * cy;
        p.a[5] = (v[0] + v[1] + v[2] + v[3]) / 4 - p.a[3] * cx - p.a[4] * cy;
        p.match = 0;
        if (!(p.a[0] * p.a[4] - p.a[1] * p.a[3] > 0)) { status = SELPHY_ERR_ARGUMENT; goto done; }
        best[count++] = p;
    } else {
        double shortSheet = sheet.w < sheet.h ? sheet.w : sheet.h, longSheet = sheet.w < sheet.h ? sheet.h : sheet.w;
        double shortScan = scan.w < scan.h ? scan.w : scan.h, longScan = scan.w < scan.h ? scan.h : scan.w;
        double most = shortScan / shortSheet;
        if (longScan / longSheet < most) most = longScan / longSheet;
        for (double k = most * 1.06; k > most * 0.3; k /= 1.05) {
            for (int quarter = 0; quarter < 4; quarter++) {
                for (int tilt = -1; tilt <= 1; tilt++) {
                    double angle = quarter * pi / 2 + tilt * 3 * pi / 180, c = cos(angle) * k, s = sin(angle) * k;
                    int lying = quarter % 2;
                    double halfW = (lying ? sheet.h : sheet.w) * k / 2, halfH = (lying ? sheet.w : sheet.h) * k / 2;
                    double slack = 0.04 * longSheet * k, step = 2 * coarse.box * k * 0.9;
                    int side = (int)(2 * coarse.box * k + 0.5);
                    if (side < 1) side = 1;
                    for (int i = 0; i < coarse.n; i++) {
                        double x = coarse.x[i] - cx, y = coarse.y[i] - cy;
                        dx[i] = (int)floor(c * x - s * y - side / 2.0 + 0.5);
                        dy[i] = (int)floor(s * x + c * y - side / 2.0 + 0.5);
                    }
                    for (double v = halfH - slack; v <= scan.h - halfH + slack; v += step) {
                        for (double u = halfW - slack; u <= scan.w - halfW + slack; u += step) {
                            int iu = (int)floor(u + 0.5), iv = (int)floor(v + 0.5);
                            placement p = { { c, -s, iu - c * cx + s * cy, s, c, iv - s * cx - c * cy }, 0 };
                            p.match = quick_correlation(&coarse, &scan, dx, dy, side, iu, iv);
                            if (p.match > 0.2) keep(best, &count, &p, cx, cy, 3 * step);
                        }
                    }
                }
            }
        }
    }

    placement result = { { 0 }, 0 };
    for (int i = 0; i < count; i++) {
        placement p = best[i];
        if (initial == NULL) refine(&coarse, &scan, p.a, 12);
        p.match = refine(&middle, &scan, p.a, 12);
        double printed = printed_match(&middle, &bare, &scan, p.a);
        if (printed >= 0 && printed < p.match) p.match = printed;
        if (is_plausible(p.a) && p.match > result.match) result = p;
    }
    if (result.match > 0) {
        placement p = result;
        p.match = refine(&fine, &scan, p.a, 10);
        if (is_plausible(p.a) && p.match > 0) result = p; else result.match = 0;
    }
    if (result.match == 0 && initial != NULL) {
        /* What was marked by hand holds, with the match it has as it is. */
        result = best[0];
        double as_is = correlation(&middle, &scan, result.a);
        result.match = as_is > 0 ? as_is : 0;
    }
    if (result.match > 0) {
        double printed = printed_match(&middle, &bare, &scan, result.a);
        if (printed >= 0 && printed < result.match) result.match = printed;
    }
    /* From pixel centres at whole numbers (selphy_chart_sample) to centres at .5, and back to the scan's own size. */
    double f = (double)factor;
    const double *a = result.a;
    double h[9] = { a[0] * f, a[1] * f, (a[2] + (a[0] + a[1]) / 2) * f - 0.5,
                    a[3] * f, a[4] * f, (a[5] + (a[3] + a[4]) / 2) * f - 0.5, 0, 0, 1 };
    memcpy(out_h, h, sizeof h);
    *out_match = result.match;

done:
    free(sheet.sums);
    free(bare.sums);
    free(scan.sums);
    free(dx);
    free(coarse.x);
    free(middle.x);
    free(fine.x);
    return status;
}
