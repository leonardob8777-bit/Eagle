#include "LaraKRW_prefix.h"   // alinea los nombres con el motor sellado (krw_init -> lk_krw_init)
#include "libkrw.h"
#include "krw_bridge.h"
#include "offsets_profile.h"
#include "lk_offsets.h"
#include "pe/lk_vfs.h"        // VFS de lara (sellada: vfs_init -> lk_vfs_init)
#include "pe/lk_sbx.h"        // sandbox de lara (sellada: sbx_escape -> lk_sbx_escape)
#include "pe/lk_apfs.h"
#include "lk_utils.h"         // proc_find_by_name (sellada: -> lk_proc_find_by_name)
#import "TaskRop/lk_RemoteCall.h" // motor RemoteCall de lara (sellado: RemoteCall -> lk_RemoteCall)
#include "lk_shim.h"
#import "lk_rc_compat.h"   // accesores que el renderer espera de lk_RemoteCall

#import <Foundation/Foundation.h>
#include <string.h>
#include <stdio.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdlib.h>
#include <sys/mount.h>

// offsets_init (de lara; el prefijo la vuelve lk_offsets_init) aplica el perfil
// firmado cacheado a gProfileExtra ANTES de krw_init. Sin esto krw_init ve
// gProfileExtra vacio y falla con PROFILE_INCOMPLETE (ane_template=0).
void offsets_init(void);

// ds_run / ds_fini: puente de lara (sellados a lk_ds_run / lk_ds_fini). ds_run
// corre el exploit (krw_init con reintentos) Y ADEMAS conecta la capa de
// ayudantes que usan VFS y sandbox: deja kernel_base, our_proc, our_task y
// g_ds_ready. Llamar krw_init() a secas deja esa capa sin inicializar, y
// vfs_init falla con "kernel R/W not ready" / no halla proc/task. ds_fini
// resetea g_ds_ready y cierra el exploit.
int ds_run(void);
void ds_fini(void);

// Renderer sellado: definido en lk_rc_lara.m (nombres lk_eagle_* via
// lk_rc_externs.h). Bajo el prefijo, RemoteCall = lk_RemoteCall.
int  lk_eagle_set_aura_studio(RemoteCall *proc, int red, int green, int blue, int mode, uint32_t flags);
void lk_eagle_configure_gallery_position(int surface, double x, double y);
void lk_eagle_configure_aura_shadow_intensity(int surface, int percent);
bool lk_eagle_configure_remote_dock_gallery(const char *directory, int frameCount, double duration, const char *frameSHA256);
bool lk_eagle_configure_island_live_gallery(const char *directory, const char *frameSHA256);
void lk_eagle_set_dock_gallery_intensity(int intensity);
void lk_eagle_set_island_gallery_shadow_intensity(int intensity);
int  lk_eagle_set_battery_aura_direct(RemoteCall *proc, int red, int green, int blue, int style);
int  lk_eagle_set_home_icon_neon(RemoteCall *proc, int style, int palette, int intensity,
                                 int red, int green, int blue);
int  lk_eagle_set_home_icon_neon_with_shadow(RemoteCall *proc, int style, int palette,
                                             int shadowPercent, int red, int green, int blue);
int  lk_eagle_set_home_label_color(RemoteCall *proc, int red, int green, int blue, int enabled);
int  lk_eagle_set_dock_capacity(RemoteCall *proc, int count);
int  lk_eagle_probe_island_cutouts(RemoteCall *proc);
int  lk_eagle_probe_dock_background(RemoteCall *proc);
int  lk_eagle_set_native_background_hidden(RemoteCall *proc, int surface, bool hidden);

// Shim de la caja sellada. Los simbolos que chocan con DarkSword el prefijo los
// reescribe a lk_* de forma transparente aqui (este archivo incluye el prefijo).

int lk_init(void)     { offsets_init(); return ds_run(); }
int lk_selftest(void) { return krw_selftest(); }
void lk_fini(void)    { ds_fini(); }

// ds_suspend_carrier / ds_resume_carrier estan declaradas en krw_bridge.h (ya
// incluido arriba) y selladas a lk_ds_* por el prefijo. Solo cierran/rearman el
// socket-carrier; no tocan gCtx ni la sesion, asi que el R/W sigue disponible al
// rearmar. El motor serializa ambas con gCarrierLock (ver libkrw.m), por eso es
// seguro llamarlas desde el hilo principal en el ciclo de vida de la app.
void lk_suspend_carrier(void) { ds_suspend_carrier(); }
int  lk_resume_carrier(void)  { return ds_resume_carrier(); }
uint64_t lk_kbase_get(void) { return kbase(); }

bool lk_access_ready(void) {
    const krw_ctx_t *ctx = krw_ctx();
    return ds_is_ready() && ctx && ctx->ready && ctx->proc && ctx->task &&
        ctx->kernel_base && ctx->kernel_base == kbase();
}

bool lk_access_profile_ready(void) {
    // offsets_init aplica exclusivamente el perfil firmado de este dispositivo.
    // No lee ni modifica los offsets o la cache de compatibilidad de DarkSword.
    return lk_access_ready() && lara_profile_ready() &&
        strcmp(lara_profile_selected_source(), "cached-signed") == 0 &&
        strcmp(lara_profile_selected_machine(), lara_profile_current_machine()) == 0 &&
        strcmp(lara_profile_selected_build(), lara_profile_current_build()) == 0;
}

uint64_t lk_access_slide(void) { return lk_access_ready() ? kslide() : 0; }
uint64_t lk_access_proc(void) { return lk_access_ready() ? krw_ctx()->proc : 0; }
uint64_t lk_access_task(void) { return lk_access_ready() ? krw_ctx()->task : 0; }
uint64_t lk_access_read64(uint64_t address) {
    uint64_t value = 0;
    if (!lk_access_ready() || kread64(address, &value) != 0) return 0;
    return value;
}
uint32_t lk_access_read32(uint64_t address) {
    uint32_t value = 0;
    if (!lk_access_ready() || kread32(address, &value) != 0) return 0;
    return value;
}
void lk_access_write64(uint64_t address, uint64_t value) {
    if (lk_access_ready() && kwrite64(address, value) != 0)
        printf("[lara-prepare] write64 failed\n");
}
void lk_access_write32(uint64_t address, uint32_t value) {
    if (lk_access_ready() && kwrite32(address, value) != 0)
        printf("[lara-prepare] write32 failed\n");
}

void lk_access_set_callbacks(lk_access_log_callback_t log,
                             lk_access_progress_callback_t progress) {
    ds_set_log_callback(log);
    ds_set_progress_callback(progress);
}
void lk_access_vfs_set_callbacks(lk_access_log_callback_t log,
                                 lk_access_progress_callback_t progress) {
    vfs_setlogcallback(log);
    vfs_setprogresscallback(progress);
}
void lk_access_sbx_set_callback(lk_access_log_callback_t log) { sbx_setlogcallback(log); }

int lk_access_vfs_init(void) { return lk_access_profile_ready() ? vfs_init() : -1; }
bool lk_access_vfs_isready(void) { return lk_access_profile_ready() && vfs_isready(); }
int lk_access_vfs_listdir(const char *path, lk_access_vfs_entry_t **out, int *count) {
    if (!out || !count) return -1;
    *out = NULL;
    *count = 0;
    if (!path || !lk_access_vfs_isready()) return -1;
    vfs_entry_t *native = NULL;
    int n = 0;
    int result = vfs_listdir(path, &native, &n);
    if (result != 0 || n < 0 || n > 10000 || (n > 0 && !native)) {
        vfs_freelisting(native);
        return result != 0 ? result : -1;
    }
    lk_access_vfs_entry_t *copy = calloc(n > 0 ? (size_t)n : 1, sizeof(*copy));
    if (!copy) {
        vfs_freelisting(native);
        return -1;
    }
    for (int i = 0; i < n; i++) {
        memcpy(copy[i].name, native[i].name, sizeof(copy[i].name) - 1);
        copy[i].d_type = native[i].d_type;
    }
    vfs_freelisting(native);
    *out = copy;
    *count = n;
    return 0;
}
void lk_access_vfs_freelisting(lk_access_vfs_entry_t *entries) { free(entries); }
int64_t lk_access_vfs_read(const char *path, void *buffer, size_t size, off_t offset) {
    if (!path || !buffer || !size || offset < 0 || !lk_access_vfs_isready()) return -1;
    return vfs_read(path, buffer, size, offset);
}
int64_t lk_access_vfs_filesize(const char *path) {
    if (!path || !lk_access_vfs_isready()) return -1;
    // La lectura de lara ya usa POSIX. Para una ruta accesible no exigir que
    // su vnode siga en ncache; stat ademas hace visible la ruta al sistema.
    struct stat status;
    if (stat(path, &status) == 0 && S_ISREG(status.st_mode) && status.st_size >= 0)
        return status.st_size;
    return vfs_filesize(path);
}
int lk_access_vfs_overwritefile(const char *target, const char *source) {
    if (!target || !source || !lk_access_vfs_isready()) return -1;
    return vfs_overwritefile(target, source);
}
int lk_access_vfs_zerofile(const char *path) {
    return path && lk_access_vfs_isready() ? vfs_zerofile(path) : -1;
}
int lk_access_vfs_zeropage(const char *path, off_t offset) {
    return path && offset >= 0 && lk_access_vfs_isready() ? vfs_zeropage(path, offset) : -1;
}
int lk_access_sbx_escape(void) {
    return lk_access_profile_ready() ? sbx_escape(lk_access_proc()) : -1;
}
uint64_t lk_access_sbx_gettoken(pid_t pid) {
    return lk_access_ready() ? sbx_gettoken(pid) : 0;
}
char *lk_access_sbx_copytoken(pid_t pid) {
    return lk_access_ready() ? sbx_copytoken(pid) : NULL;
}
char *lk_access_sbx_issue_token(const char *extension_class, const char *path) {
    return extension_class && path && lk_access_ready() ? sbx_issue_token(extension_class, path) : NULL;
}
void lk_access_sbx_freestr(char *value) { sbx_freestr(value); }
int lk_access_sbx_elevate(void) { return lk_access_ready() ? sbx_elevate() : -1; }
int lk_access_apfs_own(const char *path, uid_t uid, gid_t gid) {
    return path && lk_access_profile_ready() ? apfs_own(path, uid, gid) : -1;
}
int lk_access_apfs_mod(const char *path, mode_t permissions) {
    if (!path || !path[0] || permissions > 07777 || !lk_access_profile_ready()) return -1;

    // Pin the object before checking it. A rename or final-component symlink
    // replacement must never redirect the helper's later open to another inode.
    int descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (descriptor < 0) return -1;
    int result = -1;
    do {
        struct stat before, namedBefore, descriptorTarget;
        struct statfs filesystem;
        if (fstat(descriptor, &before) != 0 ||
            (!S_ISREG(before.st_mode) && !S_ISDIR(before.st_mode)) ||
            fstatfs(descriptor, &filesystem) != 0 ||
            strncmp(filesystem.f_fstypename, "apfs", sizeof(filesystem.f_fstypename)) != 0 ||
            lstat(path, &namedBefore) != 0 || namedBefore.st_dev != before.st_dev ||
            namedBefore.st_ino != before.st_ino ||
            (namedBefore.st_mode & S_IFMT) != (before.st_mode & S_IFMT)) break;

        // This path-only helper must be able to reopen the object on a later
        // request. On Darwin an unprivileged owner cannot reopen mode 0000,
        // even with O_EVTONLY, so reject modes that remove our DAC read access.
        uid_t effectiveUser = geteuid();
        mode_t requiredRead = S_IROTH;
        if (effectiveUser == before.st_uid) {
            requiredRead = S_IRUSR;
        } else {
            bool inGroup = getegid() == before.st_gid;
            if (!inGroup) {
                int count = getgroups(0, NULL);
                if (count < 0 || count > 4096) break;
                if (count > 0) {
                    gid_t *groups = calloc((size_t)count, sizeof(*groups));
                    if (!groups) break;
                    int received = getgroups(count, groups);
                    if (received < 0) { free(groups); break; }
                    for (int i = 0; i < received; i++) {
                        if (groups[i] == before.st_gid) inGroup = true;
                    }
                    free(groups);
                }
            }
            if (inGroup) requiredRead = S_IRGRP;
        }
        if ((permissions & requiredRead) == 0) {
            printf("[lara-permissions] mode would prevent a later reopen; request rejected\n");
            break;
        }

        // Opening /dev/fd duplicates the held object on Darwin, but stat of
        // that path returns synthetic fdesc metadata. Verify a real duplicate
        // with fstat and never use apfs_mod's path-based stat readback here.
        char descriptorPath[64];
        int length = snprintf(descriptorPath, sizeof(descriptorPath), "/dev/fd/%d", descriptor);
        if (length <= 0 || (size_t)length >= sizeof(descriptorPath)) break;
        int duplicate = open(descriptorPath, O_RDONLY | O_CLOEXEC);
        if (duplicate < 0) break;
        int duplicateStatus = fstat(duplicate, &descriptorTarget);
        close(duplicate);
        if (duplicateStatus != 0 || descriptorTarget.st_dev != before.st_dev ||
            descriptorTarget.st_ino != before.st_ino ||
            descriptorTarget.st_mode != before.st_mode) break;

        // Reuse lara's existing descriptor-to-vnode and APFS data helpers.
        // Validate the applied offset, pointers and all available metadata
        // against the pinned FD before calling the existing mode setter.
        if (off_vnode_v_data == 0) break;
        uint64_t vnode = getvnodefor(descriptorPath);
        if (!ds_isvalid(vnode) || vnode > UINT64_MAX - off_vnode_v_data) break;
        uint64_t fsNode = 0;
        if (!ds_kread64_checked(vnode + off_vnode_v_data, &fsNode) ||
            fsNode == UINT64_MAX || !ds_isvalid(fsNode) || apfs_getuid(fsNode) != before.st_uid ||
            apfs_getgid(fsNode) != before.st_gid ||
            apfs_getmode(fsNode) != before.st_mode) break;

        // Preserve type bits: this existing setter writes the whole mode field.
        mode_t expected = (before.st_mode & S_IFMT) | permissions;
        apfs_setmode(fsNode, expected);
        sync();
        struct stat after, namedAfter;
        if (fstat(descriptor, &after) != 0 || after.st_dev != before.st_dev ||
            after.st_ino != before.st_ino || after.st_mode != expected ||
            after.st_uid != before.st_uid || after.st_gid != before.st_gid ||
            lstat(path, &namedAfter) != 0 || namedAfter.st_dev != before.st_dev ||
            namedAfter.st_ino != before.st_ino || namedAfter.st_mode != expected) {
            // Namespace replacement must not leave even the held original at
            // the requested mode when this operation reports a failure.
            apfs_setmode(fsNode, before.st_mode);
            sync();
            struct stat restored;
            bool rollbackVerified = fstat(descriptor, &restored) == 0 &&
                restored.st_dev == before.st_dev && restored.st_ino == before.st_ino &&
                restored.st_mode == before.st_mode && restored.st_uid == before.st_uid &&
                restored.st_gid == before.st_gid && apfs_getmode(fsNode) == before.st_mode;
            printf("[lara-permissions] mode or namespace mismatch; rollback %s\n",
                   rollbackVerified ? "verified" : "NOT VERIFIED");
            break;
        }
        result = 0;
    } while (false);
    close(descriptor);
    return result;
}

// Etapa 2a: prueba aislada de las dos capacidades que Preparar necesita y que el
// selftest de kernel NO cubre todavia: listar la VFS, sobrescribir archivos
// temporales propios y el escape del sandbox de nuestro propio proceso.
// Requiere que lk_init() ya haya corrido (kernel R/W vivo). Devuelve 0 si todo
// pasa; negativo con la etapa que fallo. Imprime el detalle como el selftest.
// NO cablea Preparar: solo demuestra que las primitivas de lara funcionan aqui.
// El escape solo afecta a este proceso y se deshace al cerrar la app.
int lk_prepare_selftest(void) {
    const krw_ctx_t *ctx = krw_ctx();
    if (!ctx || !ctx->proc) {
        printf("[prepare-selftest] no proc (kernel no inicializado)\n");
        return -1;
    }

    // 1) VFS lista para operar.
    int vi = vfs_init();
    bool vr = vfs_isready();
    printf("[prepare-selftest] vfs_init r=%d ready=%d %s\n",
           vi, (int)vr, (vi == 0 && vr) ? "PASS" : "FAIL");
    if (vi != 0 || !vr) return -2;

    // 2) Listado de la cache de nombres; no depende de un archivo del sistema
    //    concreto que pueda no estar en cache. No modifica el directorio raiz.
    vfs_entry_t *entries = NULL;
    int count = 0;
    int listing = vfs_listdir("/", &entries, &count);
    bool listok = (listing == 0 && entries != NULL && count > 0);
    printf("[prepare-selftest] vfs_listdir(/) r=%d count=%d %s\n",
           listing, count, listok ? "PASS" : "FAIL");
    vfs_freelisting(entries);
    if (!listok) return -3;

    // 3) El primitivo implementado es overwritefile, no vfs_write. Solo se
    //    sobrescribe A (64 bytes) con B (8 bytes), ambos creados por esta prueba.
    //    Una carpeta unica evita colisiones con archivos de otras ejecuciones.
    int writeok = 0;
    @autoreleasepool {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *probeDir = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [@".eagle_vfs_" stringByAppendingString:NSUUID.UUID.UUIDString]];
        NSError *error = nil;
        if (![fm createDirectoryAtPath:probeDir withIntermediateDirectories:NO
                            attributes:nil error:&error]) {
            printf("[prepare-selftest] temporary directory FAIL: %s\n",
                   error.localizedDescription.UTF8String);
            return -4;
        }

        NSString *aPath = [probeDir stringByAppendingPathComponent:@"A"];
        NSString *bPath = [probeDir stringByAppendingPathComponent:@"B"];
        const unsigned char magic[8] = {'E', 'A', 'G', 'L', 'E', 'O', 'K', '!'};
        unsigned char seed[64];
        memset(seed, 'A', sizeof(seed));
        do {
            if (![[NSData dataWithBytes:seed length:sizeof(seed)]
                    writeToFile:aPath options:0 error:&error] ||
                ![[NSData dataWithBytes:magic length:sizeof(magic)]
                    writeToFile:bPath options:0 error:&error]) {
                printf("[prepare-selftest] temporary files FAIL: %s\n",
                       error.localizedDescription.UTF8String);
                break;
            }

            int wr = vfs_overwritefile(aPath.fileSystemRepresentation,
                                       bPath.fileSystemRepresentation);
            printf("[prepare-selftest] vfs_overwritefile(A, B) r=%d %s\n",
                   wr, wr == 0 ? "PASS" : "FAIL");
            if (wr != 0) break;

            // Lectura independiente de la VFS: comprobar los bytes reales de A.
            int fd = open(aPath.fileSystemRepresentation, O_RDONLY);
            if (fd < 0) {
                printf("[prepare-selftest] POSIX open(A) FAIL errno=%d\n", errno);
                break;
            }
            unsigned char actual[sizeof(magic)] = {0};
            size_t total = 0;
            int readError = 0;
            while (total < sizeof(actual)) {
                ssize_t n = pread(fd, actual + total, sizeof(actual) - total,
                                  (off_t)total);
                if (n < 0 && errno == EINTR) continue;
                if (n <= 0) {
                    if (n < 0) readError = errno;
                    break;
                }
                total += (size_t)n;
            }
            close(fd);
            writeok = (total == sizeof(magic) &&
                       memcmp(actual, magic, sizeof(magic)) == 0);
            printf("[prepare-selftest] POSIX readback bytes=%zu errno=%d %s\n",
                   total, readError, writeok ? "PASS" : "FAIL");
        } while (0);

        // Se limpia tanto tras el exito como tras cualquier fallo de la prueba.
        error = nil;
        if (![fm removeItemAtPath:probeDir error:&error]) {
            printf("[prepare-selftest] temporary cleanup FAIL: %s\n",
                   error.localizedDescription.UTF8String);
            writeok = 0;
        }
    }
    if (!writeok) return -4;

    // 4) Escape del sandbox de nuestro propio proceso.
    int se = sbx_escape(ctx->proc);
    printf("[prepare-selftest] sbx_escape(proc=0x%llx) r=%d %s\n",
           (unsigned long long)ctx->proc, se, se == 0 ? "PASS" : "FAIL");
    if (se != 0) return -5;

    printf("[prepare-selftest] done\n");
    return 0;
}

// Prueba aislada del motor RemoteCall de lara (la capacidad que necesitan los
// efectos visuales: Dock, Island, Aura, Live Icons). Entra en un proceso del
// sistema seguro ("aned"), le llama getpid() de forma remota y comprueba que el
// numero devuelto sea el PID real de ese proceso: eso demuestra que lara puede
// ejecutar codigo dentro de otro proceso. Requiere que lk_init() ya haya corrido
// (kernel R/W vivo); NO cierra el kernel (lo hace quien llama, con lk_fini).
// Es la comprobacion mas delicada: un perfil de offsets erroneo puede colgar o
// reiniciar el dispositivo. No cablea ningun efecto. Devuelve 0 si pasa.
//   -1 kernel no inicializado   -2 proceso objetivo no hallado
//   -3 no se pudo entrar (RemoteCall init)   -4 la llamada remota no coincidio
int lk_rc_selftest(void) {
    const krw_ctx_t *ctx = krw_ctx();
    if (!ctx || !ctx->proc) {
        printf("[rc-selftest] kernel no inicializado\n");
        return -1;
    }
    // 'aned' fallaba por tener los hilos DORMIDOS; backboardd (despierto) ya pasó,
    // así que el motor vive. Ahora probamos lo que DE VERDAD necesitan los efectos
    // (Dock/Island/Aura): entrar a SpringBoard y correr ObjC real adentro
    // (resolver clase + selector + enviar mensaje: [UIApplication sharedApplication]).
    // Si SpringBoard no se puede en ese instante (hilo dormido), caemos a
    // backboardd solo para getpid, para no perder la señal de que el motor vive.
    // Solo cambia la elección de objetivo y agrega una llamada ObjC; no toca el motor.
    @autoreleasepool {
        // --- Objetivo REAL de los efectos: SpringBoard + ObjC ---
        uint64_t sbproc = proc_find_by_name("SpringBoard");
        if (sbproc) {
            uint32_t sbpid = ds_kread32(sbproc + off_proc_p_pid);
            RemoteCall *rc = [[RemoteCall alloc]
                initWithProcess:@"SpringBoard"
                useMigFilterBypass:NO];
            if (rc) {
                uint64_t zargs[1] = {0};
                uint64_t pid = [rc doRemoteCallStableWithTimeout:100
                                                    functionName:(char *)"getpid"
                                                 functionPointer:(void *)getpid
                                                            args:zargs
                                                        argCount:0];
                // ObjC real dentro de SpringBoard: [UIApplication sharedApplication]
                uint64_t cls = remote_getClass(rc, "UIApplication");
                uint64_t sel = remote_sel(rc, "sharedApplication");
                uint64_t app = (cls && sel) ? remote_msg(rc, cls, sel, 0, 0, 0, 0) : 0;
                [rc destroyRemoteCall];
                bool pidok  = (sbpid != 0 && pid == (uint64_t)sbpid);
                bool objcok = (cls != 0 && sel != 0 && app != 0);
                printf("[rc-selftest] SpringBoard getpid=%llu(exp %u) cls=0x%llx sel=0x%llx app=0x%llx %s\n",
                       (unsigned long long)pid, sbpid,
                       (unsigned long long)cls, (unsigned long long)sel,
                       (unsigned long long)app,
                       (pidok && objcok) ? "PASS" : "FAIL");
                if (pidok && objcok) return 0;  // win completo: ObjC vivo en SpringBoard
                if (pidok)           return -5; // entró a SpringBoard pero ObjC falló
                // si no entró (pid no coincide), caemos al fallback
            } else {
                printf("[rc-selftest] SpringBoard init FAIL error=%s; pruebo backboardd\n",
                       RemoteCall.lastInitError ? RemoteCall.lastInitError.UTF8String : "none");
            }
        } else {
            printf("[rc-selftest] SpringBoard no hallado; pruebo backboardd\n");
        }
        // --- Fallback: backboardd solo getpid (confirma que el motor sigue vivo) ---
        uint64_t fbproc = proc_find_by_name("backboardd");
        if (!fbproc) {
            printf("[rc-selftest] fallback 'backboardd' no hallado\n");
            return -2;
        }
        uint32_t fbpid = ds_kread32(fbproc + off_proc_p_pid);
        RemoteCall *rc2 = [[RemoteCall alloc]
            initWithProcess:@"backboardd"
            useMigFilterBypass:NO];
        if (!rc2) {
            printf("[rc-selftest] fallback init FAIL error=%s\n",
                   RemoteCall.lastInitError ? RemoteCall.lastInitError.UTF8String : "none");
            return -3;
        }
        uint64_t zargs2[1] = {0};
        uint64_t pid2 = [rc2 doRemoteCallStableWithTimeout:100
                                              functionName:(char *)"getpid"
                                           functionPointer:(void *)getpid
                                                      args:zargs2
                                                  argCount:0];
        [rc2 destroyRemoteCall];
        bool ok2 = (fbpid != 0 && pid2 == (uint64_t)fbpid);
        printf("[rc-selftest] fallback backboardd getpid=%llu(exp %u) %s (SpringBoard no completo)\n",
               (unsigned long long)pid2, fbpid, ok2 ? "PASS-parcial" : "FAIL");
        return ok2 ? -6 : -4; // -6 = motor vive pero SpringBoard no; -4 = ni fallback
    }
    return -4; // inalcanzable; evita aviso de función no-void
}

// ===========================================================================
//  Proveedor de efectos de SpringBoard por lara (RemoteCall)
//  Abre una sesion RemoteCall de lara a SpringBoard y aplica el renderer
//  sellado (lk_eagle_set_aura_studio). Aura/Dock/Island comparten renderer.
// ===========================================================================
static RemoteCall *g_lk_sb_session = nil;   // RemoteCall -> lk_RemoteCall (prefijo)

int lk_sb_open(void) {
    const krw_ctx_t *ctx = krw_ctx();
    if (!ctx || !ctx->proc) return -1;      // kernel no listo
    if (g_lk_sb_session) return 0;          // ya abierta
    uint64_t sbproc = proc_find_by_name("SpringBoard");
    if (!sbproc) return -2;                 // SpringBoard no hallado
    @autoreleasepool {
        RemoteCall *rc = [[RemoteCall alloc] initWithProcess:@"SpringBoard"
                                          useMigFilterBypass:NO];
        if (!rc) {
            printf("[lk_sb] open FAIL error=%s\n",
                   RemoteCall.lastInitError ? RemoteCall.lastInitError.UTF8String : "none");
            return -3;                      // no se pudo entrar a SpringBoard
        }
        g_lk_sb_session = rc;               // ARC retiene la sesion
        printf("[lk_sb] SpringBoard abierto pid=%d extraThread=%d healthy=%d\n",
               (int)rc.pid, (int)rc.creatingExtraThread, (int)rc.isHealthy);
        return 0;
    }
}

bool lk_sb_is_open(void) { return g_lk_sb_session != nil; }

// pid de SpringBoard leido por el kernel de lara. El find_process_pid GLOBAL que
// ve Swift es el de DarkSword (procbyname + eagle_decrypt_kernel_read_access),
// inerte bajo lara -> devuelve -1. Aqui leemos el pid del proc con el krw de lara
// (proc_find_by_name + ds_kread32 van al puente de lara). Devuelve -1 si lara no
// esta listo, para que Swift caiga al lookup de DarkSword en sesiones DarkSword.
int lk_sb_pid(void) {
    if (!lk_access_ready()) return -1;
    uint64_t sbproc = proc_find_by_name("SpringBoard");
    if (!sbproc) return -1;
    pid_t pid = ds_kread32(sbproc + off_proc_p_pid);
    return (pid > 0) ? (int)pid : -1;
}

int lk_sb_close(void) {
    if (!g_lk_sb_session) return 0;
    @autoreleasepool {
        [g_lk_sb_session destroyRemoteCall];
        g_lk_sb_session = nil;
    }
    return 0;
}

int lk_sb_apply_aura(int surface, double x, double y, int shadowPercent,
                     int red, int green, int blue, int mode, uint32_t flags) {
    if (!g_lk_sb_session) return -100;      // sin sesion abierta
    @autoreleasepool {
        lk_eagle_configure_gallery_position(surface, x, y);
        lk_eagle_configure_aura_shadow_intensity(surface, shadowPercent);
        int r = lk_eagle_set_aura_studio(g_lk_sb_session, red, green, blue, mode, flags);
        lk_eagle_configure_gallery_position(surface, 0, 0);   // reset (como el defer del ejecutor)
        lk_eagle_configure_aura_shadow_intensity(surface, 100);
        printf("[lk_sb] apply_aura surface=%d rgb=%d,%d,%d mode=%d flags=0x%x -> %d\n",
               surface, red, green, blue, mode, flags, r);
        return r;
    }
}

// Dock gallery: posicion (superficie 0) + intensidad del dock + (opcional)
// carpeta de fotogramas + pintado. Calca EagleDockGalleryExecutor.run.
int lk_sb_apply_dock_gallery(double x, double y, int dockIntensityPercent,
                             const char *framePath, int frameCount,
                             double frameDuration, const char *frameHashes,
                             int red, int green, int blue, int mode, uint32_t flags) {
    if (!g_lk_sb_session) return -100;      // sin sesion abierta
    @autoreleasepool {
        lk_eagle_configure_gallery_position(0, x, y);
        lk_eagle_set_dock_gallery_intensity(dockIntensityPercent);
        int r;
        if (framePath && frameCount > 0) {
            if (!lk_eagle_configure_remote_dock_gallery(framePath, frameCount,
                                                        frameDuration, frameHashes)) {
                r = -29;                    // identidad de fotogramas rechazada
            } else {
                r = lk_eagle_set_aura_studio(g_lk_sb_session, red, green, blue, mode, flags);
            }
        } else {
            lk_eagle_configure_remote_dock_gallery(NULL, 0, 0, NULL);
            r = lk_eagle_set_aura_studio(g_lk_sb_session, red, green, blue, mode, flags);
        }
        lk_eagle_configure_remote_dock_gallery(NULL, 0, 0, NULL);   // reset (defer del ejecutor)
        lk_eagle_configure_gallery_position(0, 0, 0);               // reset (defer del ejecutor)
        printf("[lk_sb] apply_dock_gallery frames=%d rgb=%d,%d,%d mode=%d flags=0x%x -> %d\n",
               frameCount, red, green, blue, mode, flags, r);
        return r;
    }
}

// Island gallery: posicion (superficie 1) + (opcional) fotogramas Live +
// intensidad de sombra + pintado. Calca EagleIslandGalleryExecutor.run.
int lk_sb_apply_island_gallery(double x, double y, int shadowPercent,
                               const char *framePath, const char *frameHashes,
                               int red, int green, int blue, int mode, uint32_t flags) {
    if (!g_lk_sb_session) return -100;      // sin sesion abierta
    @autoreleasepool {
        lk_eagle_configure_gallery_position(1, x, y);
        int r;
        bool configured = framePath
            ? lk_eagle_configure_island_live_gallery(framePath, frameHashes)
            : lk_eagle_configure_island_live_gallery(NULL, NULL);
        if (!configured) {
            r = -29;                        // identidad de fotogramas rechazada
        } else {
            lk_eagle_set_island_gallery_shadow_intensity(shadowPercent);
            r = lk_eagle_set_aura_studio(g_lk_sb_session, red, green, blue, mode, flags);
        }
        lk_eagle_configure_island_live_gallery(NULL, NULL);         // reset (defer del ejecutor)
        lk_eagle_configure_gallery_position(1, 0, 0);               // reset (defer del ejecutor)
        printf("[lk_sb] apply_island_gallery hasFrames=%d rgb=%d,%d,%d mode=%d flags=0x%x -> %d\n",
               framePath ? 1 : 0, red, green, blue, mode, flags, r);
        return r;
    }
}

// Bateria: superficie 2 shadow + set_battery_aura_direct, con su reset.
// Calca EagleBatteryAuraAccess.Session.apply.
int lk_sb_apply_battery(int shadowPercent, int red, int green, int blue, int style) {
    if (!g_lk_sb_session) return -100;      // sin sesion abierta
    @autoreleasepool {
        lk_eagle_configure_aura_shadow_intensity(2, shadowPercent);
        int r = lk_eagle_set_battery_aura_direct(g_lk_sb_session, red, green, blue, style);
        lk_eagle_configure_aura_shadow_intensity(2, 100);   // reset (defer del ejecutor)
        printf("[lk_sb] apply_battery rgb=%d,%d,%d style=%d shadow=%d -> %d\n",
               red, green, blue, style, shadowPercent, r);
        return r;
    }
}

// Neon de iconos. Calca EagleHomeAppearanceAccess.Session.applyIconNeon:
// con sombra solo si intensity>0 y hay sombra (nil en Swift => shadowPercent<0 aqui).
int lk_sb_apply_icon_neon(int style, int palette, int intensity,
                          int red, int green, int blue, int shadowPercent) {
    if (!g_lk_sb_session) return -100;      // sin sesion abierta
    @autoreleasepool {
        int r;
        if (intensity > 0 && shadowPercent >= 0) {
            r = lk_eagle_set_home_icon_neon_with_shadow(g_lk_sb_session, style, palette,
                                                        shadowPercent, red, green, blue);
        } else {
            r = lk_eagle_set_home_icon_neon(g_lk_sb_session, style, palette, intensity,
                                            red, green, blue);
        }
        printf("[lk_sb] apply_icon_neon style=%d palette=%d intensity=%d rgb=%d,%d,%d shadow=%d -> %d\n",
               style, palette, intensity, red, green, blue, shadowPercent, r);
        return r;
    }
}

// Color del texto (etiqueta) de los iconos. Calca
// EagleHomeAppearanceAccess.Session.applyLabelColor.
int lk_sb_apply_label_color(int red, int green, int blue, int enabled) {
    if (!g_lk_sb_session) return -100;      // sin sesion abierta
    @autoreleasepool {
        int r = lk_eagle_set_home_label_color(g_lk_sb_session, red, green, blue, enabled ? 1 : 0);
        printf("[lk_sb] apply_label_color rgb=%d,%d,%d enabled=%d -> %d\n",
               red, green, blue, enabled, r);
        return r;
    }
}

int lk_sb_apply_dock_capacity(int count) {
    if (count < 4 || count > 6) return -101;
    if (!g_lk_sb_session) return -100;
    @autoreleasepool {
        int result = lk_eagle_set_dock_capacity(g_lk_sb_session, count);
        printf("[lk_sb] apply_dock_capacity count=%d -> %d\n", count, result);
        return result;
    }
}

int lk_sb_inspect_island_cutouts(void) {
    if (!g_lk_sb_session) return -100;
    @autoreleasepool {
        int result = lk_eagle_probe_island_cutouts(g_lk_sb_session);
        printf("[lk_sb] inspect_island_cutouts -> %d\n", result);
        return result;
    }
}

int lk_sb_inspect_dock_background(void) {
    if (!g_lk_sb_session) return -100;
    @autoreleasepool {
        int result = lk_eagle_probe_dock_background(g_lk_sb_session);
        printf("[lk_sb] inspect_dock_background -> %d\n", result);
        return result;
    }
}

int lk_sb_set_native_background_hidden(int surface, int hidden) {
    if ((surface != 0 && surface != 1) || (hidden != 0 && hidden != 1)) return -101;
    if (!g_lk_sb_session) return -100;
    @autoreleasepool {
        int result = lk_eagle_set_native_background_hidden(g_lk_sb_session, surface, hidden != 0);
        printf("[lk_sb] set_native_background_hidden surface=%d hidden=%d -> %d\n", surface, hidden, result);
        return result;
    }
}
