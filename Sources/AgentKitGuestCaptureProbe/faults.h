// Probe modes that crash while other threads print or crash too, or by running out of stack.
#ifndef PROBE_FAULTS_H
#define PROBE_FAULTS_H

/// Runs `mode` if it is one of these, and then doesn't return. Capture is already installed into `dir`.
void osw_probe_run_fault(const char *dir, const char *mode);

#endif
