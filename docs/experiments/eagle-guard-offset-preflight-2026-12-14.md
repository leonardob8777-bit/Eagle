# Preflight de offsets EXC_GUARD

Rama aislada `experiment/eagle-guard-failclosed-2026-12-14`, derivada de
`c50fec06`. Este cambio se limita a `injectguardexc` y `clearguardexc` en
`TaskRop/thread.m`. Comprueba que `t_tro`, `ast` y los campos de excepción
necesarios para la ruta anterior o posterior a iOS 18.4 tengan un offset no
cero **antes** de que `thread_get_t_tro` haga la primera lectura de kernel.

Si falta un offset, la inyección devuelve `false` sin leer ni escribir el
kernel. `clearguardexc` retorna sin acceso nativo. Los offsets configurados
con valores no cero conservan el flujo anterior y sus escrituras. No se
cambiaron valores de offset, la matriz de admisión ni `RemoteCall.m`.

## Evidencia local

`scripts/verify_guard_offset_preflight.py` extrae y compila los cuerpos
actuales de las tres funciones de producción; los ejecuta con callbacks
instrumentados. Pasaron ocho variantes de offset ausente (tres antiguas y
cinco modernas), sin llamadas a `thread_get_t_tro`, lecturas ni escrituras.
También pasaron los recorridos válidos antiguo y moderno con sus escrituras
esperadas y la inyección con `tro` ausente sin escrituras.

Pasaron asimismo `verify_guard_exception_offset_matrix.py`,
`verify_remote_call_destroy_idempotent.py`, `verify_eagle_native_names.py` y
`git diff --check`. La matriz sigue señalando cuatro filas A10 en iOS
18.4/18.5 con campos razón/tipo separados de `code`; este preflight no
resuelve esa geometría ni prueba el ABI de un dispositivo.

## Límite del cambio

Un offset no cero puede seguir siendo incorrecto. Las escrituras de
DarkSword abarcan bloques de 0x20 bytes y `clearguardexc` aún tiene retorno
`void`: sus llamadores no reciben un resultado de restauración. El recibo
EXC_GUARD y la cuarentena de una limpieza incierta requieren el trabajo de
integración descrito en
`eagle-guard-receipt-candidate-2026-12-13.md`. La fixture de host no demuestra
Prepare, aplicación visual ni restauración física en ningún modelo o versión.
