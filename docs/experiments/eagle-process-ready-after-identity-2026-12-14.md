# Publicación de KRW tras validar proceso y tarea

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-process-cache-session-audit-2026-12-14`, desde `1f37f3f1`.
No cambia matrices, offsets, sockets ni la ruta de acceso admitida.

## Hallazgo y corte

El reinicio de `cached_launchd_proc`, `cached_self_proc`, `gSelfProc` y
`gSelfTask` al comenzar `ds_run()` **ya existía** y su fixture sigue pasando.
La ventana que quedaba en `pe()` era distinta: tanto la recuperación desde
launchd como la ruta de nuevas primitivas establecían `g_ds_ready = true`
antes de resolver `our_proc` y `our_task`. Si cualquiera de esas búsquedas
fallaba, la función volvía a poner la bandera en `false`, pero durante la
búsqueda podía anunciar un KRW listo sin identidad validada. No se observó
una llamada concurrente en iPhone; el fallo reproducido es la publicación
temprana en el cuerpo nativo.

Ahora ambas rutas publican `g_ds_ready` solo después de obtener proceso y
tarea. La recuperación y las búsquedas de proceso/tarea usan las primitivas
tempranas, sin depender de `ds_is_ready()`. El log de éxito y el progreso de
esa etapa también se emiten después de la validación. La transferencia
opcional a launchd conserva su orden posterior a la bandera.

## Evidencia

`verify_darksword_identity_failure.py` ejecuta los cuerpos reales de `pe()`
y `ds_run()` con rutas de recuperación y nuevas primitivas. Antes del cambio,
su aserto nuevo falló con `KRW ready before process/task validation`. Con el
cambio, pasan falta de proceso, falta de tarea y éxito en ambas rutas; el
fixture observa que la bandera permanece falsa durante los cuatro lookups.
También pasaron `verify_darksword_validation_reset.py`,
`verify_darksword_process_cache_reset.py`,
`verify_darksword_allocation_failure.py`, `verify_eagle_native_names.py` y
`verify_eagle_log_files.py`, además de `verify_darksword_checked_read.py`,
`verify_darksword_checked_write.py`, `verify_prepare_cleanup.py` y
`verify_eagle_engine_native_boundary.py`. La última conserva el inventario
de 378 referencias `ds_*` fuera del adaptador; no se redujo por este cambio.
`verify_eagle_log_files.py` conserva la congelación del archivo nativo y
permite únicamente el cuerpo `pe()` revisado mediante hash.

El build Release iOS arm64e sin firma terminó con código cero; `file`
identificó Mach-O `arm64e`, con 33 avisos previos de aislamiento de actor y
ningún error. No se generó IPA ni se ejecutó Prepare en iPhone. El cambio no
demuestra que todos los lectores concurrentes del KRW respeten una misma
reserva: `g_ds_ready` y los datos
nativos siguen siendo globales. La vida de `control_socket`/`rw_socket` no
se modificó; retirarlos requiere verificar la liberación y los usuarios
activos. Tampoco se cambió el comportamiento de `recover_krw_primitives()`
cuando obtiene descriptores pero después falla la validación. No hay un
contexto nativo intercambiable ni independencia completa de DarkSword.
