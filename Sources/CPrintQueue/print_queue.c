#include "print_queue.h"

#include <cups/cups.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* The CUPS client API is marked deprecated on macOS in favour of the print panel, which has no
   way to read the state of a queue or a job; it still is how the system itself does it. */
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static void copy_text(char *target, size_t size, const char *text) {
    if (size == 0) return;
    snprintf(target, size, "%s", text ? text : "");
}

static cups_dest_t *find_dest(cups_dest_t *dests, int count, const char *name) {
    for (int i = 0; i < count; i++) {
        if (strcmp(dests[i].name, name) == 0) return &dests[i];
    }
    for (int i = 0; i < count; i++) {
        const char *info = cupsGetOption("printer-info", dests[i].num_options, dests[i].options);
        if (info && strcmp(info, name) == 0) return &dests[i];
    }
    return NULL;
}

int selphy_queue_status(const char *name, selphy_queue_info *out) {
    if (!name || !out) return -1;
    memset(out, 0, sizeof *out);
    out->accepting = -1;
    cups_dest_t *dests = NULL;
    int count = cupsGetDests2(CUPS_HTTP_DEFAULT, &dests);
    if (count <= 0) {
        if (dests) cupsFreeDests(count, dests);
        /* No queue at all is an answer; an error means the print system could not be asked. */
        return cupsLastError() == IPP_STATUS_OK ? 1 : -1;
    }
    cups_dest_t *dest = find_dest(dests, count, name);
    if (dest) {
        out->found = 1;
        copy_text(out->queue, sizeof out->queue, dest->name);
        const char *value = cupsGetOption("printer-state", dest->num_options, dest->options);
        out->state = value ? atoi(value) : 0;
        value = cupsGetOption("printer-is-accepting-jobs", dest->num_options, dest->options);
        if (value) out->accepting = strcmp(value, "true") == 0 ? 1 : 0;
        copy_text(out->reasons, sizeof out->reasons,
                  cupsGetOption("printer-state-reasons", dest->num_options, dest->options));
        copy_text(out->make_and_model, sizeof out->make_and_model,
                  cupsGetOption("printer-make-and-model", dest->num_options, dest->options));
        copy_text(out->marker_names, sizeof out->marker_names,
                  cupsGetOption("marker-names", dest->num_options, dest->options));
        copy_text(out->marker_levels, sizeof out->marker_levels,
                  cupsGetOption("marker-levels", dest->num_options, dest->options));
    }
    cupsFreeDests(count, dests);
    return 1;
}

static int queue_jobs(const char *queue, selphy_job_info *out, int max, int which) {
    if (!queue || !out || max <= 0) return -1;
    cups_job_t *jobs = NULL;
    int count = cupsGetJobs2(CUPS_HTTP_DEFAULT, &jobs, queue, 1, which);
    if (count < 0) return -1;
    /* The list holds the whole job history, oldest first: keep the newest `max`. */
    int written = 0;
    for (int i = count > max ? count - max : 0; i < count; i++) {
        selphy_job_info *job = &out[written++];
        memset(job, 0, sizeof *job);
        job->id = jobs[i].id;
        job->state = (int)jobs[i].state;
        job->creation_time = (long)jobs[i].creation_time;
        job->completed_time = (long)jobs[i].completed_time;
        copy_text(job->title, sizeof job->title, jobs[i].title);
    }
    if (jobs) cupsFreeJobs(count, jobs);
    return written;
}

int selphy_queue_jobs(const char *queue, selphy_job_info *out, int max) {
    return queue_jobs(queue, out, max, CUPS_WHICHJOBS_ALL);
}

int selphy_queue_active_jobs(const char *queue, selphy_job_info *out, int max) {
    return queue_jobs(queue, out, max, CUPS_WHICHJOBS_ACTIVE);
}
