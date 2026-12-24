// Guest-side crash capture: redirects stdout/stderr into a capped log file and records fatal signals and
// uncaught exceptions to a crash record. Plain C so it runs inside the guest bootstrap and under macOS tests.
#ifndef GUEST_CAPTURE_H
#define GUEST_CAPTURE_H

// The watchdog, resolver, log-filter and notification cores, so a C host gets them all from this header.
#include "osw_resolve.h"
#include "osw_watch.h"
#include "osw_logfilter.h"
#include "osw_notify_reply.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Cap on the captured log, in bytes. Past it, a truncation marker is written once and output is discarded.
#define OSW_CAPTURE_LOG_LIMIT (1024 * 1024)
#define OSW_CAPTURE_MAX_FRAMES 64

/// Creates `dir`, opens `output.log` and `crash.txt` inside it, redirects fd 1 and 2 into the log through a pipe,
/// and installs handlers for SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT and SIGFPE. Returns 0 on success.
/// The handlers record the crash, restore the default action and re-raise, so the process still dies normally.
///
/// A stack overflow is sure to be recorded only on a thread that has a signal stack (`sigaltstack`), which this sets
/// for the calling thread alone. Call it from the main thread. On any other thread, dispatch queues and Swift
/// concurrency included, an overflow ends the process but usually leaves no crash record, because the handler has too
/// little stack to run on. A thread your code starts can set a signal stack of its own, of at least 64 KB. Other crashes
/// are recorded on every thread.
int osw_capture_install(const char *dir);

/// Appends an exception record (name, reason, call stack lines) to `crash.txt`. Call from normal context.
void osw_capture_record_exception(const char *name, const char *reason, const char *const *frames, int frame_count);

#ifdef __cplusplus
}
#endif

#endif
