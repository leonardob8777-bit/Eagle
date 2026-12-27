#include "LaraKRW_prefix.h"   // alinea los nombres con el motor sellado (krw_init -> lk_krw_init)
#include "libkrw.h"
#include "lk_shim.h"

// offsets_init (de lara; el prefijo la vuelve lk_offsets_init) aplica el perfil
// firmado cacheado a gProfileExtra ANTES de krw_init. Sin esto krw_init ve
// gProfileExtra vacio y falla con PROFILE_INCOMPLETE (ane_template=0).
void offsets_init(void);

// Shim de la caja sellada. krw_init/krw_fini/kbase quedan tal cual si no chocan;
// los que chocan (p. ej. krw_init) el prefijo los reescribe a lk_* de forma
// transparente aqui, porque este archivo incluye LaraKRW_prefix.h.

int lk_init(void)     { offsets_init(); return krw_init(); }
int lk_selftest(void) { return krw_selftest(); }
void lk_fini(void)    { krw_fini(); }
uint64_t lk_kbase_get(void) { return kbase(); }
