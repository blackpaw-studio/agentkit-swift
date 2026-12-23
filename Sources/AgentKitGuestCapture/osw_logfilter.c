// See osw_logfilter.h.
#include "osw_logfilter.h"
#include <string.h>

static const char *const kNSLogSenders[] = {"Foundation", "CoreFoundation"};

int osw_log_entry_kept(const char *subsystem, const char *sender, const char *const *host_subsystems,
                       size_t host_subsystem_count) {
    if (subsystem == NULL || subsystem[0] == '\0') {
        if (sender == NULL) return 1;
        for (size_t i = 0; i < sizeof(kNSLogSenders) / sizeof(*kNSLogSenders); i++) {
            if (strcmp(sender, kNSLogSenders[i]) == 0) return 0;
        }
        return 1;
    }
    if (strncmp(subsystem, "com.apple.", strlen("com.apple.")) == 0) return 0;
    // Exact matches only: a guest's own subsystem may start with a host's.
    for (size_t i = 0; host_subsystems != NULL && i < host_subsystem_count; i++) {
        if (host_subsystems[i] != NULL && strcmp(subsystem, host_subsystems[i]) == 0) return 0;
    }
    return 1;
}
