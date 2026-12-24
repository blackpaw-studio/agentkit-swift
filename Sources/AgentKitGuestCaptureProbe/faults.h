// Probe modes that crash while other threads print or crash too, or by running out of stack.
#ifndef PROBE_FAULTS_H
#define PROBE_FAULTS_H

/// Runs `mode` if it is one of these, and then doesn't return. Capture is already installed into `dir`.
void osw_probe_run_fault(const char *dir, const char *mode);

/// Installs capture into `dir` while no thread can be started, prints 256 KB and exits: with 0 if no descriptor leaked.
void osw_probe_install_without_reader(const char *dir);

#endif
