#ifndef LK_SHIM_H
#define LK_SHIM_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Puerta minima de la "caja sellada" del motor de lara (libkrw).
// Es la UNICA superficie de lara que ve el resto de Eagle; todo lo demas
// queda renombrado con el prefijo lk_ y no choca con DarkSword/Terminus.
// Devuelven 0 en exito, != 0 en fallo. No habilitan Prepare ni efectos.

int lk_init(void);                 // corre el exploit libkrw: deja R/W de kernel
int lk_selftest(void);             // prueba lectura/escritura/restauracion
void lk_fini(void);                // cierra la sesion
uint64_t lk_kbase_get(void);     // base del kernel, o 0 si no esta listo

#ifdef __cplusplus
}
#endif

#endif // LK_SHIM_H
