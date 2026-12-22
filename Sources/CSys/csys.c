#include "csys.h"
#include <stdatomic.h>
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <dlfcn.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/sysctl.h>

static uint64_t to_ns(uint64_t t) {
    static mach_timebase_info_data_t tb;
    if (tb.denom == 0) mach_timebase_info(&tb);
    return (uint64_t)((__uint128_t)t * tb.numer / tb.denom);
}

static void fill(const struct kinfo_proc *k, cs_proc *p) {
    memset(p, 0, sizeof *p);
    p->pid = k->kp_proc.p_pid;
    p->ppid = k->kp_eproc.e_ppid;
    p->uid = k->kp_eproc.e_ucred.cr_uid;
    p->start_us = (uint64_t)k->kp_proc.p_starttime.tv_sec * 1000000ull + (uint64_t)k->kp_proc.p_starttime.tv_usec;
    p->status = k->kp_proc.p_stat;
    strncpy(p->comm, k->kp_proc.p_comm, sizeof p->comm - 1);
}

int cs_list(cs_proc **out) {
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    for (int attempt = 0; attempt < 4; attempt++) {
        size_t len = 0;
        if (sysctl(mib, 4, NULL, &len, NULL, 0) != 0) return -1;
        len += 64 * sizeof(struct kinfo_proc);  // processes may appear between the two calls
        struct kinfo_proc *k = malloc(len);
        if (!k) return -1;
        if (sysctl(mib, 4, k, &len, NULL, 0) != 0) {
            free(k);
            continue;
        }
        int n = (int)(len / sizeof *k);
        cs_proc *res = calloc((size_t)n + 1, sizeof *res);
        if (!res) {
            free(k);
            return -1;
        }
        for (int i = 0; i < n; i++) fill(&k[i], &res[i]);
        free(k);
        *out = res;
        return n;
    }
    return -1;
}

bool cs_one(int32_t pid, cs_proc *out) {
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, pid};
    struct kinfo_proc k;
    size_t len = sizeof k;
    if (sysctl(mib, 4, &k, &len, NULL, 0) != 0 || len == 0) return false;
    fill(&k, out);
    return out->pid == pid;
}

bool cs_usage_get(int32_t pid, cs_usage *u) {
    struct rusage_info_v6 r;
    memset(&r, 0, sizeof r);
    if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&r) != 0) return false;
    u->cpu_ns = to_ns(r.ri_user_time + r.ri_system_time);
    u->footprint = r.ri_phys_footprint;
    u->disk_read = r.ri_diskio_bytesread;
    u->disk_written = r.ri_diskio_byteswritten;
    u->energy_nj = r.ri_energy_nj;
    return true;
}

int cs_threads(int32_t pid) {
    struct proc_taskinfo t;
    return proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &t, sizeof t) == (int)sizeof t ? t.pti_threadnum : 0;
}

bool cs_background(int32_t pid) {
    // getpriority() reports only what a process asked for itself, these flags know both.
    struct proc_bsdinfo b;
    return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, sizeof b) == (int)sizeof b && (b.pbi_flags & (PROC_FLAG_DARWINBG | PROC_FLAG_EXT_DARWINBG));
}

int cs_path(int32_t pid, char *buf, uint32_t size) {
    int n = proc_pidpath(pid, buf, size);
    return n > 0 ? n : 0;
}

int cs_cwd(int32_t pid, char *buf, uint32_t size) {
    struct proc_vnodepathinfo v;
    if (proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &v, sizeof v) != (int)sizeof v) return 0;
    return (int)strlcpy(buf, v.pvi_cdir.vip_path, size);
}

int cs_args(int32_t pid, char *out, int size) {
    int mib[3] = {CTL_KERN, KERN_PROCARGS2, pid};
    int argmax = 0;
    size_t len = sizeof argmax;
    if (sysctlbyname("kern.argmax", &argmax, &len, NULL, 0) != 0 || argmax <= 0) return 0;
    char *raw = malloc((size_t)argmax);
    if (!raw) return 0;
    len = (size_t)argmax;
    int written = 0;
    if (sysctl(mib, 3, raw, &len, NULL, 0) == 0 && len > sizeof(int)) {
        int argc;
        memcpy(&argc, raw, sizeof argc);
        const char *p = raw + sizeof argc, *end = raw + len;
        while (p < end && *p) p++;   // executable path
        while (p < end && !*p) p++;  // padding
        // Stops after argc strings: the environment that follows may hold passwords.
        for (int i = 0; i < argc && p < end; i++) {
            if (i > 0 && written < size - 1) out[written++] = '\n';
            while (p < end && *p) {
                if (written < size - 1) out[written++] = *p;
                p++;
            }
            p++;
        }
    }
    free(raw);
    out[written] = 0;
    return written;
}

int32_t cs_responsible(int32_t pid) {
    typedef pid_t (*fn)(pid_t);
    static fn f;
    static bool looked;
    if (!looked) {
        f = (fn)dlsym(RTLD_DEFAULT, "responsibility_get_pid_responsible_for_pid");
        looked = true;
    }
    pid_t r = f ? f(pid) : pid;
    return r > 0 ? r : pid;
}

// Only real adapters: a VPN's traffic would otherwise be counted twice. Asking for a name walks all the interfaces,
// so the answer is kept by number. The menu bar and the sampler ask from different threads, hence the atomics.
static bool real_adapter(unsigned index) {
    static _Atomic unsigned char known[256];
    static _Atomic unsigned calls;
    // Numbers may be given again after an adapter is unplugged.
    if (atomic_fetch_add(&calls, 1) % 4096 == 4095) for (int i = 0; i < 256; i++) atomic_store(&known[i], 0);
    unsigned char k = index < 256 ? atomic_load(&known[index]) : 0;
    if (k == 0) {
        char name[IF_NAMESIZE] = {0};
        if (!if_indextoname(index, name)) return false;
        k = !strncmp(name, "en", 2) || !strncmp(name, "pdp_ip", 6) ? 1 : 2;
        if (index < 256) atomic_store(&known[index], k);
    }
    return k == 1;
}

bool cs_net_total(uint64_t *in, uint64_t *out) {
    int mib[6] = {CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0};
    size_t len = 0;
    if (sysctl(mib, 6, NULL, &len, NULL, 0) != 0) return false;
    len += 4096;
    char *buf = malloc(len);
    if (!buf) return false;
    if (sysctl(mib, 6, buf, &len, NULL, 0) != 0) {
        free(buf);
        return false;
    }
    *in = *out = 0;
    for (char *p = buf; p + sizeof(struct if_msghdr) <= buf + len;) {
        struct if_msghdr *h = (struct if_msghdr *)p;
        if (h->ifm_msglen == 0) break;
        if (h->ifm_type == RTM_IFINFO2) {
            struct if_msghdr2 *m = (struct if_msghdr2 *)p;
            if (real_adapter(m->ifm_index)) {
                *in += m->ifm_data.ifi_ibytes;
                *out += m->ifm_data.ifi_obytes;
            }
        }
        p += h->ifm_msglen;
    }
    free(buf);
    return true;
}

// Temperature sensors of Apple silicon. Private IOKit calls, so everything is allowed to be missing.
typedef struct __IOHIDEventSystemClient *HIDClient;
typedef struct __IOHIDServiceClient *HIDService;
typedef struct __IOHIDEvent *HIDEvent;

int cs_temps(cs_temp *out, int max) {
    static HIDClient client;
    static bool tried;
    static CFArrayRef (*copy_services)(HIDClient);
    static HIDEvent (*copy_event)(HIDService, int64_t, int32_t, int64_t);
    static CFTypeRef (*copy_property)(HIDService, CFStringRef);
    static double (*float_value)(HIDEvent, int32_t);
    if (!tried) {
        tried = true;
        HIDClient (*create)(CFAllocatorRef) = dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientCreate");
        int (*set_matching)(HIDClient, CFDictionaryRef) = dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientSetMatching");
        copy_services = dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientCopyServices");
        copy_event = dlsym(RTLD_DEFAULT, "IOHIDServiceClientCopyEvent");
        copy_property = dlsym(RTLD_DEFAULT, "IOHIDServiceClientCopyProperty");
        float_value = dlsym(RTLD_DEFAULT, "IOHIDEventGetFloatValue");
        if (create && set_matching && copy_services && copy_event && copy_property && float_value) {
            client = create(kCFAllocatorDefault);
            int page = 0xff00, usage = 5;
            CFNumberRef v[2] = {CFNumberCreate(NULL, kCFNumberIntType, &page), CFNumberCreate(NULL, kCFNumberIntType, &usage)};
            CFStringRef k[2] = {CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage")};
            CFDictionaryRef d = CFDictionaryCreate(NULL, (const void **)k, (const void **)v, 2,
                                                   &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
            if (client) set_matching(client, d);
            CFRelease(d);
            CFRelease(v[0]);
            CFRelease(v[1]);
        }
    }
    if (!client) return 0;
    CFArrayRef services = copy_services(client);
    if (!services) return 0;
    int n = 0;
    for (CFIndex i = 0; i < CFArrayGetCount(services) && n < max; i++) {
        HIDService s = (HIDService)CFArrayGetValueAtIndex(services, i);
        CFTypeRef name = copy_property(s, CFSTR("Product"));
        HIDEvent e = copy_event(s, 15, 0, 0);  // 15 = temperature
        if (name && e && CFGetTypeID(name) == CFStringGetTypeID()) {
            double t = float_value(e, 15 << 16);
            if (t > 0 && t < 130 && CFStringGetCString(name, out[n].name, sizeof out[n].name, kCFStringEncodingUTF8))
                out[n++].celsius = t;
        }
        if (name) CFRelease(name);
        if (e) CFRelease(e);
    }
    CFRelease(services);
    return n;
}

// Fans, read-only, through the system management controller.
typedef struct {
    uint32_t key;
    struct { uint8_t major, minor, build, reserved; uint16_t release; } vers;
    struct { uint16_t version, length; uint32_t cpu, gpu, mem; } limit;
    struct { uint32_t size, type; uint8_t attributes; } info;
    uint8_t result, status, command;
    uint32_t data32;
    uint8_t bytes[32];
} smc_msg;
_Static_assert(sizeof(smc_msg) == 80, "layout the driver expects");

static uint32_t code(const char *s) {
    return (uint32_t)s[0] << 24 | (uint32_t)s[1] << 16 | (uint32_t)s[2] << 8 | (uint32_t)s[3];
}

static bool smc_read(io_connect_t c, const char *key, double *value) {
    smc_msg in, res;
    size_t size = sizeof res;
    memset(&in, 0, sizeof in);
    memset(&res, 0, sizeof res);
    in.key = code(key);
    in.command = 9;  // key info
    if (IOConnectCallStructMethod(c, 2, &in, sizeof in, &res, &size) != KERN_SUCCESS || res.result != 0) return false;
    uint32_t type = res.info.type;
    in.info.size = res.info.size;
    in.command = 5;  // read bytes
    size = sizeof res;
    memset(&res, 0, sizeof res);
    if (IOConnectCallStructMethod(c, 2, &in, sizeof in, &res, &size) != KERN_SUCCESS || res.result != 0) return false;
    if (type == code("flt ")) {
        float f;
        memcpy(&f, res.bytes, sizeof f);
        *value = f;
    } else if (type == code("fpe2")) {
        *value = ((res.bytes[0] << 8) | res.bytes[1]) / 4.0;
    } else if (type == code("ui8 ")) {
        *value = res.bytes[0];
    } else {
        return false;
    }
    return true;
}

int cs_fans(double *rpm, int max) {
    static io_connect_t c;
    static bool tried;
    if (!tried) {
        tried = true;
        io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
        if (s) {
            if (IOServiceOpen(s, mach_task_self(), 0, &c) != KERN_SUCCESS) c = 0;
            IOObjectRelease(s);
        }
    }
    double count = 0;
    if (!c || !smc_read(c, "FNum", &count)) return 0;
    int n = 0;
    for (int i = 0; i < (int)count && i < 10 && n < max; i++) {
        char key[5] = {'F', (char)('0' + i), 'A', 'c', 0};
        if (smc_read(c, key, &rpm[n])) n++;
    }
    return n;
}
