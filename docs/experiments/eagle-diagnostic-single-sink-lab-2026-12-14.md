# Núcleo único de archivo para diagnósticos: laboratorio

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-diagnostic-single-sink-2026-12-14`, desde `e7155121`.
No se modificó `EagleSources`, no se enlazó el prototipo a Eagle y no se
generó IPA. Continúa el recibo de inode dividido de la rama aislada
`experiment/eagle-diagnostic-shared-sink-2026-12-14` y la
[puerta de aislamiento](eagle-prepare-diagnostic-isolation-2026-12-14.md).
El primer informe permanece en esa otra rama; su conclusión se reproduce
aquí sin copiar un segundo descriptor a producción.

## Contrato probado

`scripts/fixtures/EagleDiagnosticSingleSinkCandidate.swift` posee un único
descriptor de directorio y, cuando está activo, un único descriptor de log.
Todas las operaciones sobre el archivo y la cola de presentación usan el
mismo bloqueo. `append` completa su intento de escritura antes de retornar y
asigna una secuencia solo a un registro íntegro. `drainForPresentation` entrega
los registros confirmados una vez, en el orden de escritura, sin repetir la
escritura en disco. La cola visual se acota a 400 eventos como la vista actual;
el archivo no se acorta por ese límite.

Al abrir, comprueba descriptor y nombre de directorio y archivo con `dev+ino`,
tipo regular para el archivo y un solo enlace; usa `O_NOFOLLOW`, `O_NONBLOCK`,
`O_CLOEXEC` y creación exclusiva. Ambos inodes quedan fijados mientras vive
el sink. `clear` trunca ese mismo descriptor;
`stop` cierra y `open` solo vuelve a aceptar el inode anterior. Si se sustituye
el pathname, ninguna de esas rutas adopta el nuevo ocupante. Un enlace duro
añadido después de abrir también detiene nuevas escrituras. Un fallo después
de escribir algunos bytes se devuelve como `uncertainWrite`, separado del
fallo limpio; no se entrega como línea completa a la UI y el sink bloquea
nuevas escrituras hasta un `clear` explícito del mismo inode. `sync` solicita
`fsync`, sin prometer durabilidad frente a
pérdida de energía en iPhone.

`python3 scripts/verify_diagnostic_single_sink_candidate.py` compiló y
ejecutó el prototipo con el aislamiento principal y comprobación estricta de
concurrencia, tratando advertencias como errores. Pasaron:

- 400 escrituras concurrentes con igualdad exacta entre archivo, secuencias
  y entrega única; `append` frente a `clear` bajo el mismo bloqueo.
- Escritura síncrona desde worker mientras el hilo principal esperaba, seguida
  de una sola entrega visual.
- `stop`/reapertura del mismo inode; reemplazo del pathname con archivo regular
  rechazado sin tocarlo; reemplazo del directorio padre también rechazado;
  recuperación al restaurar los nombres e inodes originales.
- Symlink, hardlink, enlace duro añadido tras abrir y FIFO rechazados sin
  modificar el archivo ajeno.
- Fallo de escritura antes del primer byte frente a fallo parcial de tres
  bytes: resultado distinto y ninguna línea falsa en la cola visual. `EINTR`
  repetido termina tras un presupuesto acotado en vez de dejar el worker
  ocupado indefinidamente; si ya se escribieron bytes, conserva la cuarentena.
  Un transporte inyectado que informa más bytes de los solicitados también
  queda incierto y bloquea el siguiente append.
- Comprobación de tipos para iPhoneOS `arm64e` con aislamiento estricto.

## Límite para integrar

Este candidato **solo modela el archivo y la cola**, no implementa captura de
stdout/stderr, lectura incremental UTF-8, filtrado, rotación de archivos,
actualización `@Published` ni el ciclo completo de `EagleDiagnosticLogger`.
Tampoco se ha medido una escritura real desde Prepare en iPhone. La ruta
productiva conserva sus 33 advertencias de aislamiento en el build anterior;
este laboratorio no intenta silenciarlas.

La identidad de pathname se comprueba antes de escribir o truncar, pero un
rename externo inmediatamente después puede mover el inode fijado y dejar
una línea confirmada en un archivo ya desplazado. El prototipo supone un
directorio privado con escritores cooperativos; no promete atomicidad frente
a un proceso que renombre a la vez. Además, un `close` que devuelve error deja
ambiguo si el descriptor sigue abierto. El laboratorio informa el error, pero
no mantiene aún un recibo de cuarentena que impida reabrir en ese caso. Ese
recibo y una política de recuperación son obligatorios antes de usarlo como
único dueño en producción.

La migración debe inyectar **la misma instancia** del sink en el logger visible
y en `EagleDarkSwordKernelCacheCapture`; crear dos instancias, aunque ambas
sean seguras individualmente, volvería a dividir el historial. Hay que mover
`capture`, `stopcapture`, espejo de consola, rotación y reapertura al mismo
dueño o demostrar un protocolo equivalente con el mismo descriptor. La
presentación en MainActor debe drenar los registros confirmados sin invocar
`Logger.log` otra vez. `getbmhash`/`syskcpath` necesitan recibir esa capacidad
segura en vez del global aislado. El verificador del logger fija hoy una
proyección histórica exacta; antes de cambiarla hay que conservar sus pruebas
de comportamiento para archivo, UI, búsqueda, filtros y ciclo de captura.

Hasta completar esa migración y un build iOS, este prototipo no debe entrar
en `EagleSources` ni presentarse como arreglo productivo del logger.
