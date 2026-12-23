// Which Logger/os_log entries the guest's log hook copies into `oslog.txt`. Plain C so the macOS tests check the same
// rule.
#ifndef OSW_LOGFILTER_H
#define OSW_LOGFILTER_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 1 when an entry belongs to the guest app: never `com.apple.*`, never one of `host_subsystems`, and never an `NSLog`
/// line (no subsystem, sent by Foundation), which already reaches `output.log` through stderr. Any other subsystem,
/// including one under the guest's own bundle ID, is kept. A NULL `subsystem` counts as empty.
///
/// `host_subsystems` holds `host_subsystem_count` strings: every subsystem that shares the guest's process and isn't the
/// guest's, so the host app's own and that of any runtime embedded in it. They match exactly, never as prefixes. NULL or
/// a count of 0 means there are none, and a NULL entry is skipped. Nothing is kept from one call to the next.
int osw_log_entry_kept(const char *subsystem, const char *sender, const char *const *host_subsystems,
                       size_t host_subsystem_count);

#ifdef __cplusplus
}
#endif

#endif
