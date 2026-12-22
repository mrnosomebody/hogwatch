// Thin C layer over the kernel calls that are awkward or private from Swift.
#ifndef CSYS_H
#define CSYS_H
#include <stdbool.h>
#include <stdint.h>
#include <sys/types.h>

typedef struct {
    int32_t pid, ppid;
    uint32_t uid;
    uint64_t start_us;  // together with pid identifies a process: pids are reused
    int32_t status;     // SSTOP = 4, SZOMB = 5
    char comm[17];
} cs_proc;

typedef struct {
    uint64_t cpu_ns, footprint, disk_read, disk_written, energy_nj;
} cs_usage;

typedef struct {
    char name[64];
    double celsius;
} cs_temp;

// All processes. The caller frees *out. Returns the count or -1.
int cs_list(cs_proc **out);
// One process, false when it is gone.
bool cs_one(int32_t pid, cs_proc *out);
// Counters since the start of a process. False without the right to look (other users' processes).
bool cs_usage_get(int32_t pid, cs_usage *out);
int cs_threads(int32_t pid);
// Put into the background class by itself or, as we do it, from outside.
bool cs_background(int32_t pid);
int cs_path(int32_t pid, char *buf, uint32_t size);
// Working folder of a process. Returns its length, 0 when not allowed.
int cs_cwd(int32_t pid, char *buf, uint32_t size);
// Command line, arguments separated by \n. Returns its length, 0 when not allowed.
int cs_args(int32_t pid, char *buf, int size);
// The app on whose behalf a helper runs (Safari for its web pages); the pid itself when unknown.
int32_t cs_responsible(int32_t pid);
// Bytes through physical interfaces since boot.
bool cs_net_total(uint64_t *in, uint64_t *out);
int cs_temps(cs_temp *out, int max);
int cs_fans(double *rpm, int max);
#endif
