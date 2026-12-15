// Link-only iPhoneOS probe. It is never shipped or run with a synthetic image.
// The caller must hold an exclusive XPF operation lease and call this after
// xpf_start_with_kernel_path returns, before xpf_stop zeroes gXPF.
#include "xpf.h"
#include <sys/stat.h>

int eagle_xpf_shipped_fd_identity(struct stat *opened) {
    if (!opened || gXPF.kernelFd < 0) return -1;
    return fstat(gXPF.kernelFd, opened);
}
