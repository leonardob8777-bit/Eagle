#ifndef LK_SHIM_H
#define LK_SHIM_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

// Puerta minima de la "caja sellada" del motor de lara (libkrw).
// Es la UNICA superficie de lara que ve el resto de Eagle; todo lo demas
// queda renombrado con el prefijo lk_ y no choca con DarkSword/Terminus.
// Las pruebas aisladas no habilitan Prepare ni efectos. El adaptador de Prepare
// conserva la sesion y verifica por separado perfil, VFS y sandbox.

int lk_init(void);                 // corre el exploit libkrw: deja R/W de kernel
int lk_selftest(void);             // prueba lectura/escritura/restauracion
int lk_prepare_selftest(void);     // prueba VFS (leer/escribir) + escape de sandbox
int lk_rc_selftest(void);          // prueba RemoteCall: llamada remota a otro proceso
void lk_fini(void);                // cierra la sesion

// Ciclo de vida del socket-carrier KRKW. Cierra el carrier antes de que iOS
// mate la app por force-quit (el switcher no corre atexit), y lo rearma al
// volver a primer plano. Ambas son seguras sin sesion: suspend es no-op si no
// hay carrier activo; resume devuelve <0 si no hay R/W de kernel. No cierran la
// sesion (gCtx se conserva), solo el socket, para poder rearmar sin re-Preparar.
void lk_suspend_carrier(void);     // llamar en didEnterBackground, ya inactivo
int  lk_resume_carrier(void);      // llamar en didBecomeActive; <0 si no hay sesion
uint64_t lk_kbase_get(void);     // base del kernel, o 0 si no esta listo

// --- Proveedor de efectos de SpringBoard por lara (RemoteCall) --------------
// Abre/cierra una sesion RemoteCall de lara hacia SpringBoard y aplica los
// efectos de galeria. Aura, Dock e Island comparten el mismo renderer sellado
// (lk_eagle_set_aura_studio); de momento se expone Aura. A diferencia de las
// pruebas aisladas, esto SI dibuja un efecto: usarlo solo tras un Prepare valido.
int  lk_sb_open(void);     //  0 ok; -1 kernel no listo; -2 SpringBoard no hallado; -3 no se pudo entrar
bool lk_sb_is_open(void);
int  lk_sb_pid(void);      //  pid de SpringBoard leido por el kernel de lara; -1 si lara no esta listo
int  lk_sb_close(void);    //  cierra y destruye la sesion
// Aplica (o retira) Aura con la sesion abierta. surface: id de superficie;
// x,y: posicion; shadowPercent 0-100; r,g,b 0-255; mode: modo del efecto;
// flags: mascara de modulos (mascara de retiro para quitar). Devuelve el codigo
// del renderer (0 ok; negativos = rechazo del renderer), o -100 si no hay sesion.
int  lk_sb_apply_aura(int surface, double x, double y, int shadowPercent,
                      int red, int green, int blue, int mode, uint32_t flags);

// Galerias (fotogramas propios detras del Dock / dentro de Island). Repiten la
// secuencia nativa EXACTA de los ejecutores DarkSword, pero con la sesion lara
// y el renderer sellado. framePath/frameHashes NULL => sin fotogramas (color
// solido). Devuelven el mismo codigo que lk_sb_apply_aura (-100 sin sesion,
// -29 si no se pudo fijar la identidad de los fotogramas).
int  lk_sb_apply_dock_gallery(double x, double y, int dockIntensityPercent,
                              const char *framePath, int frameCount,
                              double frameDuration, const char *frameHashes,
                              int red, int green, int blue, int mode, uint32_t flags);
int  lk_sb_apply_island_gallery(double x, double y, int shadowPercent,
                                const char *framePath, const char *frameHashes,
                                int red, int green, int blue, int mode, uint32_t flags);

// Bateria, neon de iconos y color de etiqueta por el renderer sellado de lara.
// Repiten la secuencia nativa de los apply de las vistas DarkSword
// (BatteryAuraView, HomeIconNeonView, HomeLabelColorView), pero con la sesion
// lara. Mismo contrato: -100 sin sesion; negativos = rechazo del renderer; >=0 ok.
// Bateria: shadowPercent 0-100 (superficie 2); style = estilo de glow.
int  lk_sb_apply_battery(int shadowPercent, int red, int green, int blue, int style);
// Neon de iconos: style/palette/intensity del neon; shadowPercent < 0 => sin sombra.
int  lk_sb_apply_icon_neon(int style, int palette, int intensity,
                           int red, int green, int blue, int shadowPercent);
// Color del texto (etiqueta) de los iconos; enabled 0/1.
int  lk_sb_apply_label_color(int red, int green, int blue, int enabled);
// Capacidad estandar del Dock: 4...6. 0 verificado; -100 sin sesion; -101 fuera de rango.
int  lk_sb_apply_dock_capacity(int count);
// Lectura explicita: estado >= 0, no significa soporte de Island separada.
int  lk_sb_inspect_island_cutouts(void);
// Lectura explicita del fondo del Dock; no aplica cambios ni acredita soporte.
int  lk_sb_inspect_dock_background(void);
// Propiedad de fondo nativo: superficie 0 Island/1 Dock; hidden 0/1.
// 0 verificado, -100 sin sesion, -101 argumentos invalidos; no es bitmask.
int  lk_sb_set_native_background_hidden(int surface, int hidden);

// Superficie de Prepare: nombres propios y tipos propios, sin importar los
// headers crudos de lara (ni su prefijo) al bridging header de Swift.
typedef void (*lk_access_log_callback_t)(const char *message);
typedef void (*lk_access_progress_callback_t)(double progress);
typedef struct {
    char name[256];
    uint8_t d_type;
} lk_access_vfs_entry_t;

bool lk_access_ready(void);
bool lk_access_profile_ready(void);
uint64_t lk_access_slide(void);
uint64_t lk_access_proc(void);
uint64_t lk_access_task(void);
uint64_t lk_access_read64(uint64_t address);
uint32_t lk_access_read32(uint64_t address);
void lk_access_write64(uint64_t address, uint64_t value);
void lk_access_write32(uint64_t address, uint32_t value);
void lk_access_set_callbacks(lk_access_log_callback_t log,
                             lk_access_progress_callback_t progress);
void lk_access_vfs_set_callbacks(lk_access_log_callback_t log,
                                 lk_access_progress_callback_t progress);
void lk_access_sbx_set_callback(lk_access_log_callback_t log);

int lk_access_vfs_init(void);
bool lk_access_vfs_isready(void);
int lk_access_vfs_listdir(const char *path, lk_access_vfs_entry_t **out, int *count);
void lk_access_vfs_freelisting(lk_access_vfs_entry_t *entries);
int64_t lk_access_vfs_read(const char *path, void *buffer, size_t size, off_t offset);
int64_t lk_access_vfs_filesize(const char *path);
int lk_access_vfs_overwritefile(const char *target, const char *source);
int lk_access_vfs_zerofile(const char *path);
int lk_access_vfs_zeropage(const char *path, off_t offset);

int lk_access_sbx_escape(void);
uint64_t lk_access_sbx_gettoken(pid_t pid);
char *lk_access_sbx_copytoken(pid_t pid);
char *lk_access_sbx_issue_token(const char *extension_class, const char *path);
void lk_access_sbx_freestr(char *value);
int lk_access_sbx_elevate(void);
int lk_access_apfs_own(const char *path, uid_t uid, gid_t gid);
// Permissions only (0000-07777). File-type bits are preserved from lstat.
int lk_access_apfs_mod(const char *path, mode_t permissions);

#ifdef __cplusplus
}
#endif

#endif // LK_SHIM_H
