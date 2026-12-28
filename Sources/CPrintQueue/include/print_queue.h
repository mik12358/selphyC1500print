#ifndef SELPHY_PRINT_QUEUE_H
#define SELPHY_PRINT_QUEUE_H

/* Access to the local print system (CUPS): the state of a printer queue and of the user's own jobs,
   and one JPEG sent to a queue as it is. Nothing here changes a queue or cancels another job. */

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    /* 1 when a queue with this name (or this display name) exists. */
    int found;
    /* IPP printer-state: 3 idle, 4 processing, 5 stopped; 0 unknown. */
    int state;
    /* printer-is-accepting-jobs: 1 yes, 0 no, -1 unknown. */
    int accepting;
    char queue[256];
    char reasons[1024];
    char make_and_model[256];
    /* Where the queue sends its jobs (device-uri): an address, or the printer's Bonjour name. */
    char device_uri[1024];
    /* marker-names and marker-levels (comma-separated), as the queue reports its supplies; empty
       when it reports none. Levels are percentages; -1, -2 and -3 are IPP's "no level",
       "unknown" and "some left". */
    char marker_names[512];
    char marker_levels[256];
} selphy_queue_info;

typedef struct {
    int id;
    /* IPP job-state: 3 pending, 4 held, 5 processing, 6 stopped, 7 canceled, 8 aborted, 9 completed. */
    int state;
    long creation_time;
    long completed_time;
    char title[256];
} selphy_job_info;

/* Fills `out` for the queue named `name` (queue name or display name). Returns 1 when the print
   system answered (found tells whether the queue exists), -1 when it could not be asked. */
int selphy_queue_status(const char *name, selphy_queue_info *out);

/* The current user's jobs on `queue` (queue name), all states; at most `max`. Returns the number
   written, or -1 when the print system could not be asked. */
int selphy_queue_jobs(const char *queue, selphy_job_info *out, int max);
/* The same, only the jobs not finished yet (pending, held, processing, stopped): a short list,
   for following a sheet while it prints. */
int selphy_queue_active_jobs(const char *queue, selphy_job_info *out, int max);

/* Sends a JPEG to the queue named `name` (queue name or display name) for `paper` (a PPD name), in black
   and white if `grayscale`: the queue of an AirPrint printer hands it to the printer byte for byte. Returns the job's id, or -1
   with the reason in `problem`. */
int selphy_queue_print_jpeg(const char *name, const void *data, size_t length, const char *title, const char *paper,
                            int copies, int grayscale, char *problem, size_t problem_size);

/* Looks up on the local network the computer or printer behind a Bonjour service (`name` as people
   read it, `type` such as "_ipp._tcp"), waiting at most `timeout_ms`. Returns 1 with its host name in
   `host` and its port in `port` (unless NULL), 0 when nobody answered in time, -1 when the lookup failed. */
int selphy_resolve_service(const char *name, const char *type, const char *domain, int timeout_ms,
                           char *host, size_t host_size, int *port);

/* Asks the printer itself, over IPP, how a job it was given ended: the newest finished one named `title`,
   except those in `excluded`. The queue's own word is not enough: it calls "completed" also a job cancelled on
   the printer, or lost when it was switched off. Jobs known to have finished more than `longest_ago` seconds
   ago are left out: they are of an earlier print of the same photo. `ago` is how long ago the job finished, -1 when
   the printer does not say. Returns 1 with the printer's `job` id and `state` (7 canceled,
   8 aborted, 9 completed), 0 when it lists none, -1 when it does not answer. Prints and changes nothing. */
int selphy_printer_finished_job(const char *host, int port, int encrypted, const char *resource, const char *title,
                                const int *excluded, int excluded_count, int longest_ago, int timeout_ms,
                                int *job, int *state, int *ago);

#ifdef __cplusplus
}
#endif

#endif
