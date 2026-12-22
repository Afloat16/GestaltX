#include "GXProbeShim.h"

#include <xpc/xpc.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

typedef xpc_connection_t (*gx_create_fn)(const char *, dispatch_queue_t, unsigned long);
typedef void (*gx_sethandler_fn)(xpc_connection_t, void (^)(xpc_object_t));
typedef void (*gx_activate_fn)(xpc_connection_t);
typedef void (*gx_cancel_fn)(xpc_connection_t);

int gx_xpc_probe(const char *name, int timeout_ms, char *out, size_t outlen) {
    gx_create_fn create = (gx_create_fn)dlsym(RTLD_DEFAULT, "xpc_connection_create_mach_service");
    gx_sethandler_fn setHandler = (gx_sethandler_fn)dlsym(RTLD_DEFAULT, "xpc_connection_set_event_handler");
    gx_activate_fn activate = (gx_activate_fn)dlsym(RTLD_DEFAULT, "xpc_connection_activate");
    if (activate == NULL) {
        activate = (gx_activate_fn)dlsym(RTLD_DEFAULT, "xpc_connection_resume");
    }
    gx_cancel_fn cancel = (gx_cancel_fn)dlsym(RTLD_DEFAULT, "xpc_connection_cancel");

    if (create == NULL || setHandler == NULL || activate == NULL || cancel == NULL) {
        snprintf(out, outlen, "xpc symbols missing (create=%p handler=%p activate=%p cancel=%p)",
                 (void *)create, (void *)setHandler, (void *)activate, (void *)cancel);
        return -2;
    }

    __block int gotError = 0;
    char *desc = calloc(1, 256);
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);

    xpc_connection_t conn = create(name, NULL, 0);
    if (conn == NULL) {
        snprintf(out, outlen, "create returned NULL");
        return -2;
    }

    setHandler(conn, ^(xpc_object_t event) {
        if (xpc_get_type(event) == XPC_TYPE_ERROR) {
            const char *d = xpc_dictionary_get_string(event, XPC_ERROR_KEY_DESCRIPTION);
            snprintf(desc, 256, "%s", d != NULL ? d : "xpc error");
            gotError = 1;
            dispatch_semaphore_signal(sem);
        }
    });
    activate(conn);

    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)timeout_ms * NSEC_PER_MSEC));

    if (gotError) {
        snprintf(out, outlen, "denied/invalid: %s", desc);
    } else {
        snprintf(out, outlen, "reachable (no error in %dms)", timeout_ms);
    }
    cancel(conn);
    // 不 free(desc)：cancel 之后 libxpc 还可能异步回调一次 XPC_ERROR_CONNECTION_INVALID，
    // 回调会往 desc 里写；在这里 free 会造成 use-after-free（已在真机上炸过一次）。
    return gotError ? 1 : 0;
}

// ---------------------------------------------------------------------------
// 内核控制 socket 探测（utun / NECP / pf）
// ---------------------------------------------------------------------------

#include <sys/socket.h>
#include <sys/ioctl.h>
#include <sys/ioccom.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>

struct gx_ctl_info {
    u_int32_t ctl_id;
    char ctl_name[96];
};

struct gx_sockaddr_ctl {
    u_char sc_len;
    u_char sc_family;
    u_int16_t ss_sysaddr;
    u_int32_t sc_id;
    u_int32_t sc_unit;
    u_int32_t sc_reserved[5];
};

#define GX_CTLIOCGINFO _IOWR('N', 3, struct gx_ctl_info)
#define GX_AF_SYS_CONTROL 2
#define GX_SYSPROTO_CONTROL 2

int gx_kctl_probe(const char *name, char *out, size_t outlen) {
    int fd = socket(PF_SYSTEM, SOCK_DGRAM, GX_SYSPROTO_CONTROL);
    if (fd < 0) {
        snprintf(out, outlen, "socket(PF_SYSTEM): errno %d (%s)", errno, strerror(errno));
        return -1;
    }
    struct gx_ctl_info info;
    memset(&info, 0, sizeof(info));
    strlcpy(info.ctl_name, name, sizeof(info.ctl_name));
    if (ioctl(fd, GX_CTLIOCGINFO, &info) != 0) {
        int e = errno;
        snprintf(out, outlen, "ioctl(CTLIOCGINFO): errno %d (%s)", e, strerror(e));
        close(fd);
        return -1;
    }
    struct gx_sockaddr_ctl sc;
    memset(&sc, 0, sizeof(sc));
    sc.sc_len = sizeof(sc);
    sc.sc_family = AF_SYSTEM;
    sc.ss_sysaddr = GX_AF_SYS_CONTROL;
    sc.sc_id = info.ctl_id;
    if (connect(fd, (struct sockaddr *)&sc, sizeof(sc)) != 0) {
        int e = errno;
        snprintf(out, outlen, "ctl_id=%u connect: errno %d (%s)", info.ctl_id, e, strerror(e));
        close(fd);
        return -1;
    }
    snprintf(out, outlen, "ctl_id=%u connect OK", info.ctl_id);
    close(fd);
    return 0;
}

int gx_necp_open_probe(void) {
    typedef int (*necp_open_fn)(int);
    necp_open_fn f = (necp_open_fn)dlsym(RTLD_DEFAULT, "necp_open");
    if (f == NULL) return -1000;
    int fd = f(0);
    if (fd < 0) return errno;
    close(fd);
    return 0;
}

int gx_pf_open_probe(void) {
    int fd = open("/dev/pf", O_RDWR);
    if (fd < 0) return errno;
    close(fd);
    return 0;
}

int gx_sandbox_init_probe(const char *profile) {
    typedef int (*fn_t)(const char *, uint64_t, char **);
    fn_t f = (fn_t)dlsym(RTLD_DEFAULT, "sandbox_init");
    if (f == NULL) return -1000;
    char *err = NULL;
    int rc = f(profile, 1 /* SANDBOX_NAMED */, &err);
    int e = errno;
    if (err) free(err);
    return rc == 0 ? 0 : (e ? e : -1);
}

