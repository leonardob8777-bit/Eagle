# Limpieza `EXC_GUARD` de iOS 16: caracterización de fallos

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-guard-cleanup-next-2026-12-14`, desde `5289ce42`.
Este corte no modifica `thread.m`, `RemoteCall.m`, sus siete llamadores de
`clearguardexc`, Prepare ni las matrices de compatibilidad.

## Hallazgo en los cuerpos reales

`clearguardexc` sigue devolviendo `void`. Si la lectura de AST falla, el
transporte actual entrega cero indistinguible de un cero válido y la función
puede escribir ese cero, perdiendo otros bits. Si la escritura se omite o
muta parcialmente, sus llamadores no reciben un resultado incierto. También
escribe aun si `thread_get_t_tro` devuelve cero, comportamiento que hoy busca
evitar un crash y que no se puede invertir sin probar los siete caminos.
Estos fallos ya estaban reproducidos por
[`characterize_guard_exception_failures.py`](../../scripts/characterize_guard_exception_failures.py).

La función real `rc_ios16_clear_guard_ast_from_cpu` calcula `cpuData` desde el
hilo, lee `cpu.pending_ast`, borra `AST_GUARD` y vuelve a leer. No comprueba
`cpu.active_thread` antes de escribir ni comunica el resultado: su firma es
`void`. [`characterize_ios16_guard_cpu_clear.py`](../../scripts/characterize_ios16_guard_cpu_clear.py)
extrae ese cuerpo de `RemoteCall.m` y lo ejecuta con un transporte simulado.
Reprodujo estos estados:

| Caso inyectado | Resultado observado |
| --- | --- |
| Sin `cpuData` o AST ya limpio | No se escribe. |
| Escritura aceptada | El bit desaparece en el mock. |
| Escritura omitida | El bit sigue presente; la función retorna sin avisar. |
| Primera lectura devuelve cero pese al bit real | La función omite la limpieza sin avisar. |
| Escritura omitida y lectura final devuelve cero | No hay resultado que conserve incertidumbre; el bit real sigue presente. |
| CPU cambia de hilo durante la resolución de `cpuData` | La función borra el bit de esa CPU sin comprobar el hilo activo. |

El fixture pasa en macOS, con ASan/UBSan y sintaxis iPhoneOS `arm64e`.
Su `PASS` significa que caracterizó la ruta actual, **no** que la limpieza sea
segura. La CPU y el hilo son mocks; no se ejecutó ninguna escritura kernel,
excepción Mach o restauración en iPhone.

## Condición antes de cambiar producción

El [recibo por sesión](eagle-guard-session-owner-lab-2026-12-14.md) ya modela
ocho hilos para launchd iOS 16 y la retención de estados inciertos. Falta
darle propiedad real de handler, hilo y CPU durante las cuatro inyecciones y
siete limpiezas de `RemoteCall.m`. La limpieza debe comprobar identidad antes
y después, conservar el AST/código originales, comparar la escritura de
restauración y propagar resultado `restored` o `uncertain` al llamador.
Un valor cero observado por `ds_kread32` no demuestra lectura válida; el
backend necesita lectura con error explícito. Un `BOOL` añadido a una función
`void` tampoco bastaría si los llamadores ignoran el resultado o responden
la excepción mientras persiste una mutación incierta.

Por eso este corte deja la ruta comunitaria intacta. El siguiente candidato
debe ejecutar los siete caminos reales bajo fallo inyectado y preservar los
ocho recibos de launchd; después necesitará prueba física por modelo/build.
No se generó IPA.
