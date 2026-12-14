# Identidad de validación en reintentos de DarkSword

Rama aislada `experiment/eagle-ds-validation-reset-2026-12-14`, derivada de
`4cb4bb97` de la integración. El cambio se limita a `ds_run()`: al comenzar
un nuevo intento pone a cero `our_proc`, `our_task`, `kernel_base` y
`kernel_slide`, además de `g_ds_ready` como hacía antes. No cierra sockets,
borra primitivas persistidas, modifica offsets ni abre modelos/versiones.

Antes del cambio, un intento previo podía dejar direcciones no nulas. La
ruta recuperada y la ruta de explotación pueden marcar `g_ds_ready` y después
fallar al obtener el proceso o la tarea actuales. Ambas pueden devolver cero
desde `pe()`. El adaptador Swift exige `ds_is_ready()` y direcciones no nulas
para publicar Prepare. Sin reiniciar los valores, esas direcciones podían
provenir del intento anterior y producir un falso resultado verificado.

`verify_darksword_validation_reset.py` extrae el cuerpo real de `ds_run()` y
lo ejecuta con fallos de asignación, fallo de `pe()`, un resultado que marca
ready pero no entrega identidad, y un resultado con identidad nueva. Exige
que se borren los cuatro valores en los tres primeros casos, que el resultado
nuevo se conserve y que los descriptores de socket no cambien. El fixture
compila y corre en macOS y pasa sintaxis `arm64e-apple-ios16.0`. Pasan también
los verificadores de primitivas KRW comprobadas, selección del motor, limpieza
de Prepare y nombres nativos.

Esto evita una clase de falso éxito, pero **no demuestra que las direcciones
nuevas correspondan al proceso correcto**: la verificación actual comprueba
que no sean cero, no hace lectura de identidad ligada a una sesión nativa.
`procbypid()` y `proc_self()` mantienen cachés globales; el transporte de
DarkSword conserva sockets deliberadamente y no ofrece `ds_close`. Limpiar
esas cachés o cerrar sockets al reintentar requiere una transición con dueño,
operaciones en vuelo, validación de cada dirección y semántica de liberación
probada en hardware. La variante todavía no fue compilada con Xcode ni
ejecutada en un iPhone.
