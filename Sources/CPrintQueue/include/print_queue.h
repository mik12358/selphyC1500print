#ifndef SELPHY_PRINT_QUEUE_H
#define SELPHY_PRINT_QUEUE_H

/* Read-only access to the local print system (CUPS) for the state of a printer queue and of the
   user's own jobs. Nothing here prints, changes a queue or cancels a job. */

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

#ifdef __cplusplus
}
#endif

#endif
