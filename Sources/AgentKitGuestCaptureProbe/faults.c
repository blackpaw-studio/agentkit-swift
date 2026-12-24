// See faults.h. A step that waits gives up after WAIT_LIMIT_MS and exits with STUCK_EXIT.
#include "faults.h"
#include "GuestCapture.h"
#include <alloca.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define WAIT_LIMIT_MS 20000
#define STUCK_EXIT 70
#define LEAK_EXIT 71
#define PRINTER_COUNT 4
// Followed by the number of bytes of stack to use first.
#define LARGE_FRAMES_MODE "overflow-on-thread-with-large-frames-"
// PIPE_BUF: a write this long goes into the pipe whole or not at all.
#define LINE_LENGTH 512

static void wait_until(int (*is_done)(void *), void *context) {
    for (int waited = 0; waited < WAIT_LIMIT_MS; waited++) {
        if (is_done(context)) return;
        usleep(1000);
    }
    _exit(STUCK_EXIT);
}

static pthread_t start_thread(void *(*body)(void *), void *argument) {
    pthread_t thread;
    if (pthread_create(&thread, NULL, body, argument) != 0) _exit(STUCK_EXIT);
    return thread;
}

static void write_null(void) {
    volatile int *pointer = NULL;
    *pointer = 1;
}

// MARK: - Printing during a crash

static int suspend_capture_reader(void *unused) {
    (void)unused;
    thread_act_array_t threads;
    mach_msg_type_number_t count = 0;
    if (task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS) return 0;
    int suspended = 0;
    for (mach_msg_type_number_t i = 0; i < count; i++) {
        char name[64] = "";
        pthread_t thread = pthread_from_mach_thread_np(threads[i]);
        if (thread) pthread_getname_np(thread, name, sizeof(name));
        if (strcmp(name, "osw-capture") == 0) suspended = thread_suspend(threads[i]) == KERN_SUCCESS;
    }
    return suspended;
}

static _Atomic int g_printing;

static void *print_forever(void *unused) {
    (void)unused;
    char noise[LINE_LENGTH];
    memset(noise, 'x', sizeof(noise));
    noise[sizeof(noise) - 1] = '\n';
    for (int first = 1;; first = 0) {
        write(STDOUT_FILENO, noise, sizeof(noise));
        if (first) atomic_fetch_add(&g_printing, 1);
    }
    return NULL;
}

static int all_printing(void *unused) {
    (void)unused;
    return atomic_load(&g_printing) == PRINTER_COUNT;
}

/// Fills the output pipe, then crashes while other threads refill it. `<dir>/last-line.txt` gets the last line that
/// went in before them. Capture's reader is suspended, so what the log holds is what the crash handler copied.
static void crash_while_printing(const char *dir) {
    wait_until(suspend_capture_reader, NULL);
    // The printers must not sleep on a full pipe: a sleeping writer is slow to refill it.
    fcntl(STDOUT_FILENO, F_SETFL, fcntl(STDOUT_FILENO, F_GETFL) | O_NONBLOCK);
    char line[LINE_LENGTH + 1], last[32] = "";
    for (int i = 0;; i++) {
        char label[32];
        snprintf(label, sizeof(label), "line %d.", i);
        snprintf(line, sizeof(line), "%-*s\n", LINE_LENGTH - 1, label);
        if (write(STDOUT_FILENO, line, LINE_LENGTH) != LINE_LENGTH) break;
        strcpy(last, label);
    }
    char path[1024];
    snprintf(path, sizeof(path), "%s/last-line.txt", dir);
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0 || write(fd, last, strlen(last)) < 0) _exit(STUCK_EXIT);
    close(fd);
    for (int i = 0; i < PRINTER_COUNT; i++) start_thread(print_forever, NULL);
    wait_until(all_printing, NULL);
    write_null();
}

// MARK: - Stack overflows

static volatile int g_recursion_ends = 0;

__attribute__((noinline, disable_tail_calls)) static int recurse(int depth) {
    volatile char frame[256];
    frame[0] = (char)depth;
    if (g_recursion_ends) return 0;
    return recurse(depth + 1) + frame[0];
}

static void *overflow(void *unused) {
    (void)unused;
    return (void *)(intptr_t)recurse(0);
}

static void *overflow_with_signal_stack(void *unused) {
    static char stack[64 * 1024];
    stack_t alternate = {.ss_sp = stack, .ss_size = sizeof(stack), .ss_flags = 0};
    if (sigaltstack(&alternate, NULL) != 0) _exit(STUCK_EXIT);
    return overflow(unused);
}

// Tells the compiler that all of a buffer is used, so that it keeps the stack frame at its full size.
#define KEEP_WHOLE(buffer) __asm__ volatile("" ::"r"(buffer) : "memory")

/// A frame of more than a page is checked before the stack pointer moves, so the fault leaves up to a frame's size of
/// stack: enough for the kernel to start the crash handler, but often not enough for the handler to finish.
__attribute__((noinline, disable_tail_calls)) static int recurse_with_large_frames(int depth) {
    volatile char frame[6 * 1024];
    KEEP_WHOLE(frame);
    if (g_recursion_ends) return 0;
    return recurse_with_large_frames(depth + 1) + frame[0];
}

/// Uses `offset` bytes of stack first, which decides how much is left at the fault.
static void *overflow_with_large_frames(void *offset) {
    volatile char *used = alloca((size_t)(intptr_t)offset + 1);
    KEEP_WHOLE(used);
    return (void *)(intptr_t)(recurse_with_large_frames(0) + used[0]);
}

static void overflow_on(void *(*body)(void *), void *argument) {
    start_thread(body, argument);
    usleep(WAIT_LIMIT_MS * 1000);
    _exit(STUCK_EXIT);
}

// MARK: - Crashes on two threads

/// Whether the crash record named by the context has been started.
static int record_started(void *path) {
    struct stat info;
    return stat(path, &info) == 0 && info.st_size > 0;
}

__attribute__((noinline, disable_tail_calls)) static void *crash_deep(void *depth) {
    // Many frames to write out, so the second crash comes while this one's record is unfinished.
    if ((intptr_t)depth > 0) crash_deep((void *)((intptr_t)depth - 1));
    write_null();
    return NULL;
}

/// The reason is written a byte at a time, so this record takes thousands of writes.
static void *record_long_exception(void *unused) {
    static char reason[8 * 1024];
    memset(reason, 'r', sizeof(reason) - 1);
    const char *frames[] = {"0 probe 0x1 main + 4"};
    osw_capture_record_exception("LongException", reason, frames, 1);
    abort();
    return unused;
}

/// Runs `first` on another thread and returns that thread once it has started its record.
static pthread_t start_record(const char *dir, void *(*first)(void *), void *argument) {
    char path[1024];
    snprintf(path, sizeof(path), "%s/crash.txt", dir);
    pthread_t thread = start_thread(first, argument);
    // Spins: the rest of the record takes less than a millisecond.
    for (long spins = 0; !record_started(path); spins++) if (spins > 50000000) _exit(STUCK_EXIT);
    return thread;
}

/// Crashes on this thread during the other's record. Raised, because a debugger stops for good at a trap instruction.
static void crash_during_record(const char *dir, void *(*first)(void *), void *argument) {
    start_record(dir, first, argument);
    raise(SIGTRAP);
}

/// Sends the thread writing its record another signal, as `raise` on a dispatch worker can.
static void signal_during_record(const char *dir) {
    pthread_kill(start_record(dir, crash_deep, (void *)(intptr_t)50), SIGTRAP);
    usleep(WAIT_LIMIT_MS * 1000);
    _exit(STUCK_EXIT);
}

/// What a parallel loop with a bug in its body does: every thread crashes at the same time, here from two signals.
static void crash_iteration(void *unused, size_t index) {
    (void)unused;
    if (index % 2) raise(SIGTRAP);
    write_null();
}

// MARK: - No reader

static _Atomic int g_threads_fail;

/// This program's `pthread_create`, capture's calls included: the system's own, unless a mode makes it fail.
int pthread_create(pthread_t *thread, const pthread_attr_t *attributes, void *(*body)(void *), void *argument) {
    typedef int (*create_fn)(pthread_t *, const pthread_attr_t *, void *(*)(void *), void *);
    if (atomic_load(&g_threads_fail)) return EAGAIN;
    create_fn create = (create_fn)dlsym(RTLD_NEXT, "pthread_create");
    return create ? create(thread, attributes, body, argument) : EAGAIN;
}

static int open_descriptor_count(void) {
    int count = 0;
    for (int fd = 0; fd < 256; fd++) count += fcntl(fd, F_GETFD) != -1;
    return count;
}

void osw_probe_install_without_reader(const char *dir) {
    atomic_store(&g_threads_fail, 1);
    int before = open_descriptor_count();
    if (osw_capture_install(dir) == 0) _exit(STUCK_EXIT);
    if (open_descriptor_count() != before) _exit(LEAK_EXIT);
    char line[LINE_LENGTH];
    memset(line, 'y', sizeof(line));
    line[sizeof(line) - 1] = '\n';
    // Four times what a pipe holds.
    for (int i = 0; i < 512; i++) write(i % 2 ? STDOUT_FILENO : STDERR_FILENO, line, sizeof(line));
    exit(0);
}

void osw_probe_run_fault(const char *dir, const char *mode) {
    if (strcmp(mode, "crash-while-printing") == 0) crash_while_printing(dir);
    if (strcmp(mode, "overflow") == 0) overflow(NULL);
    if (strcmp(mode, "overflow-on-thread") == 0) overflow_on(overflow, NULL);
    if (strcmp(mode, "overflow-on-thread-with-signal-stack") == 0) overflow_on(overflow_with_signal_stack, NULL);
    if (strncmp(mode, LARGE_FRAMES_MODE, strlen(LARGE_FRAMES_MODE)) == 0) {
        overflow_on(overflow_with_large_frames, (void *)(intptr_t)atoi(mode + strlen(LARGE_FRAMES_MODE)));
    }
    if (strcmp(mode, "crash-during-crash") == 0) crash_during_record(dir, crash_deep, (void *)(intptr_t)50);
    if (strcmp(mode, "signal-during-crash") == 0) signal_during_record(dir);
    if (strcmp(mode, "crash-during-exception") == 0) crash_during_record(dir, record_long_exception, NULL);
    if (strcmp(mode, "crash-in-parallel-loop") == 0) dispatch_apply_f(8, DISPATCH_APPLY_AUTO, NULL, crash_iteration);
}
