// See faults.h. A step that waits gives up after WAIT_LIMIT_MS and exits with STUCK_EXIT.
#include "faults.h"
#include <fcntl.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define WAIT_LIMIT_MS 20000
#define STUCK_EXIT 70
#define PRINTER_COUNT 4
// PIPE_BUF: a write this long goes into the pipe whole or not at all.
#define LINE_LENGTH 512

static void wait_until(int (*is_done)(void *), void *context) {
    for (int waited = 0; waited < WAIT_LIMIT_MS; waited++) {
        if (is_done(context)) return;
        usleep(1000);
    }
    _exit(STUCK_EXIT);
}

static void start_thread(void *(*body)(void *), void *argument) {
    pthread_t thread;
    if (pthread_create(&thread, NULL, body, argument) != 0) _exit(STUCK_EXIT);
    pthread_detach(thread);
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

void osw_probe_run_fault(const char *dir, const char *mode) {
    if (strcmp(mode, "crash-while-printing") == 0) crash_while_printing(dir);
}
