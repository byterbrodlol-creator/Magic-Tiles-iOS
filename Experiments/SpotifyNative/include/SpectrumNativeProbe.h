#ifndef SPECTRUM_NATIVE_PROBE_H
#define SPECTRUM_NATIVE_PROBE_H
#include <stdint.h>
#include <stdbool.h>
typedef struct Probe Probe;
Probe *spectrum_probe_start(const char *client_id, const char *token, const char *uri);
uint64_t spectrum_probe_snapshot(const Probe *handle);
bool spectrum_probe_command(const Probe *handle, uint32_t action, uint32_t value);
void spectrum_probe_destroy(Probe *handle);
#endif
