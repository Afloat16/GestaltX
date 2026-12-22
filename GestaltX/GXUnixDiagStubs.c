// SPDX-License-Identifier: GPL-3.0-only
//
// Weak fallbacks for the loopback diagnostic entry points. The Rust
// unix_diag module is not yet wired into the checked-in xcframework build;
// when it is, its strong definitions replace these at link time.

#include <stddef.h>

__attribute__((weak)) char *gx_unix_diag(void) { return NULL; }
__attribute__((weak)) char *gx_unix_pair(const char *name, const char *pairing_path) {
    (void)name;
    (void)pairing_path;
    return NULL;
}
__attribute__((weak)) char *gx_unix_coredevice(const char *pairing_path) {
    (void)pairing_path;
    return NULL;
}
