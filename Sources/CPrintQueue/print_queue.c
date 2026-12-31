#include "print_queue.h"

#include <arpa/inet.h>
#include <cups/cups.h>
#include <dns_sd.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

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
        /* No queue at all is an answer (CUPS says "not found"); another error means the print system
           could not be asked. */
        ipp_status_t status = cupsLastError();
        return status == IPP_STATUS_OK || status == IPP_STATUS_ERROR_NOT_FOUND ? 1 : -1;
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
        copy_text(out->device_uri, sizeof out->device_uri,
                  cupsGetOption("device-uri", dest->num_options, dest->options));
        copy_text(out->marker_names, sizeof out->marker_names,
                  cupsGetOption("marker-names", dest->num_options, dest->options));
        copy_text(out->marker_levels, sizeof out->marker_levels,
                  cupsGetOption("marker-levels", dest->num_options, dest->options));
    }
    cupsFreeDests(count, dests);
    return 1;
}

int selphy_queue_print_jpeg(const char *name, const void *data, size_t length, const char *title, const char *paper,
                            int copies, int grayscale, char *problem, size_t problem_size) {
    copy_text(problem, problem_size, "");
    if (!name || !data || length == 0 || !paper) return -1;
    cups_dest_t *dests = NULL;
    int count = cupsGetDests2(CUPS_HTTP_DEFAULT, &dests);
    cups_dest_t *dest = find_dest(dests, count, name);
    int job = 0;
    if (dest) {
        char number[16];
        snprintf(number, sizeof number, "%d", copies > 0 ? copies : 1);
        cups_option_t *options = NULL;
        int given = cupsAddOption("PageSize", paper, 0, &options);
        given = cupsAddOption("MediaType", "photographic", given, &options);
        given = cupsAddOption("copies", number, given, &options);
        if (grayscale) given = cupsAddOption("ColorModel", "Gray", given, &options);
        /* A JPEG past the paper covers it: with the borderless paper that is what the printer does by itself
           ("auto"), and all it does when the queue does not pass this on. */
        given = cupsAddOption("print-scaling", "fill", given, &options);
        const char *shown = title && *title ? title : "SELPHY";
        job = cupsCreateJob(CUPS_HTTP_DEFAULT, dest->name, shown, given, options);
        if (job > 0) {
            int sent = cupsStartDocument(CUPS_HTTP_DEFAULT, dest->name, job, shown, CUPS_FORMAT_JPEG, 1) == HTTP_STATUS_CONTINUE
                && cupsWriteRequestData(CUPS_HTTP_DEFAULT, data, length) == HTTP_STATUS_CONTINUE;
            /* Finished in any case: it closes the request. */
            if (cupsFinishDocument(CUPS_HTTP_DEFAULT, dest->name) != IPP_STATUS_OK || !sent) {
                copy_text(problem, problem_size, cupsLastErrorString());
                cupsCancelJob2(CUPS_HTTP_DEFAULT, dest->name, job, 0);
                job = -1;
            }
        }
        cupsFreeOptions(given, options);
    }
    if (job <= 0 && problem_size > 0 && !problem[0]) copy_text(problem, problem_size, cupsLastErrorString());
    cupsFreeDests(count, dests);
    return job > 0 ? job : -1;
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

int selphy_printer_finished_job(const char *host, int port, int encrypted, const char *resource, const char *title,
                                const int *excluded, int excluded_count, int longest_ago, int timeout_ms,
                                int *job, int *state, int *ago) {
    if (!host || !resource || !title || !job || !state || !ago) return -1;
    *ago = -1;
    *job = 0;
    *state = 0;
    http_t *http = httpConnect2(host, port, NULL, AF_UNSPEC, encrypted ? HTTP_ENCRYPTION_ALWAYS : HTTP_ENCRYPTION_IF_REQUESTED,
                                1, timeout_ms, NULL);
    if (!http) return -1;
    httpSetTimeout(http, timeout_ms / 1000.0, NULL, NULL);
    char uri[1024];
    httpAssembleURI(HTTP_URI_CODING_ALL, uri, sizeof uri, encrypted ? "ipps" : "ipp", NULL, host, port, resource);
    static const char * const wanted[] = { "job-id", "job-name", "job-state", "time-at-completed", "job-printer-up-time" };
    ipp_t *request = ippNewRequest(IPP_OP_GET_JOBS);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_URI, "printer-uri", NULL, uri);
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_NAME, "requesting-user-name", NULL, cupsUser());
    ippAddString(request, IPP_TAG_OPERATION, IPP_TAG_KEYWORD, "which-jobs", NULL, "completed");
    ippAddStrings(request, IPP_TAG_OPERATION, IPP_TAG_KEYWORD, "requested-attributes", 5, NULL, wanted);
    ipp_t *answer = cupsDoRequest(http, request, resource);
    int found = answer ? 0 : -1;
    int id = 0, value = 0, same = 0, finished = 0, now = 0;
    /* One group of attributes per job, with a separator (no name) between them. */
    for (ipp_attribute_t *item = answer ? ippFirstAttribute(answer) : NULL;; item = ippNextAttribute(answer)) {
        const char *name = item ? ippGetName(item) : NULL;
        if (!name || ippGetGroupTag(item) != IPP_TAG_JOB) {
            int taken = 0;
            for (int i = 0; i < excluded_count; i++) if (excluded[i] == id) taken = 1;
            /* Both on the printer's own clock, which starts when it is switched on. */
            int age = finished > 0 && now >= finished ? now - finished : -1;
            if (same && !taken && value >= IPP_JSTATE_CANCELED && age <= longest_ago && id > *job) {
                *ago = age;
                *job = id;
                *state = value;
                found = 1;
            }
            id = value = same = finished = now = 0;
            if (!item) break;
            continue;
        }
        if (strcmp(name, "job-id") == 0) id = ippGetInteger(item, 0);
        else if (strcmp(name, "job-state") == 0) value = ippGetInteger(item, 0);
        else if (strcmp(name, "time-at-completed") == 0) finished = ippGetInteger(item, 0);
        else if (strcmp(name, "job-printer-up-time") == 0) now = ippGetInteger(item, 0);
        else if (strcmp(name, "job-name") == 0) {
            const char *text = ippGetString(item, 0, NULL);
            same = text && strcmp(text, title) == 0;
        }
    }
    ippDelete(answer);
    httpClose(http);
    return found;
}

typedef struct {
    char *host;
    size_t size;
    int port;
    int answer;
} resolved_service;

static void DNSSD_API service_resolved(DNSServiceRef ref, DNSServiceFlags flags, uint32_t interface, DNSServiceErrorType error,
                                       const char *full_name, const char *host, uint16_t port, uint16_t text_length,
                                       const unsigned char *text, void *context) {
    (void)ref; (void)flags; (void)interface; (void)full_name; (void)text_length; (void)text;
    resolved_service *result = context;
    if (error == kDNSServiceErr_NoError && host) {
        copy_text(result->host, result->size, host);
        result->port = ntohs(port);
        result->answer = 1;
    } else {
        result->answer = -1;
    }
}

static long long now_ms(void) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return (long long)now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

int selphy_resolve_service(const char *name, const char *type, const char *domain, int timeout_ms,
                           char *host, size_t host_size, int *port) {
    if (!name || !type || !host || host_size == 0) return -1;
    copy_text(host, host_size, "");
    resolved_service result = { host, host_size, 0, 0 };
    DNSServiceRef ref = NULL;
    if (DNSServiceResolve(&ref, 0, kDNSServiceInterfaceIndexAny, name, type, domain, service_resolved, &result)
        != kDNSServiceErr_NoError) return -1;
    long long end = now_ms() + timeout_ms;
    while (result.answer == 0) {
        long long left = end - now_ms();
        if (left <= 0) break;
        struct pollfd ready = { DNSServiceRefSockFD(ref), POLLIN, 0 };
        if (poll(&ready, 1, (int)left) > 0 && DNSServiceProcessResult(ref) != kDNSServiceErr_NoError) result.answer = -1;
    }
    DNSServiceRefDeallocate(ref);
    if (port) *port = result.port;
    return result.answer;
}
