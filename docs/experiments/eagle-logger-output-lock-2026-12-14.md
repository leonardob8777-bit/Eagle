# Cierre serializado del descriptor de diagnóstico

Rama aislada `experiment/eagle-logger-concurrency-2026-12-14`, desde
`bb41d725`. Este corte protege una carrera concreta sin cambiar la
arquitectura de Prepare ni el formato de los logs.

Antes, `emit()` leía `ogstdout` mientras `stopcapture()` podía restaurar,
cerrar y poner en `-1` ese mismo descriptor. Si el sistema reciclaba el número
de descriptor entre ambas operaciones, una línea podía ir a otra salida.
Un `captureLock` nuevo serializa el ciclo completo de `capture` y
`stopcapture`, incluso el setter del handler y el cierre del pipe. El
`fileLock` recursivo existente cubre la transición de descriptores y la
duplicación del `ogstdout` usado por `emit`; el orden siempre es
`captureLock` antes de `fileLock`. `emit` escribe al duplicado fuera del lock,
de modo que un pipe original lleno no detiene `stopcapture` ni la siguiente
captura, y el descriptor no puede ser reciclado hacia otra salida. Un
`outputWriteLock` separado serializa emisores para que un pipe bloqueado no
acumule duplicados de descriptor. Solo `emit` toma ese lock, siempre antes de
`fileLock`; capture/stop no lo toman. `log()` todavía puede esperar su propia
escritura a la consola, como antes.
Dos llamadas a `stopcapture` no pueden retener un pipe viejo mientras una
nueva captura publica otro. `log()` conserva su
escritura síncrona al archivo bajo ese mismo lock. `stopcapture` desactiva el
handler de lectura antes de tomar `fileLock` y cierra los handles del pipe tras
soltar `fileLock` para evitar esperar a un callback que también lo necesita.

El fixture `verify_eagle_diagnostic_logger.py` conserva la proyección exacta
del logger histórico salvo el corte contado, ejecuta la implementación Swift
real y añade doce ciclos de capture/stop con logs concurrentes. Un segundo
fixture sostiene `captureLock` mientras dos `stopcapture` y un `capture`
compiten desde workers; ninguno puede cruzar la puerta ni sustituir el pipe
activo hasta soltarla. Otro caso llena el pipe original, bloquea un `emit`,
escribe otra línea al pipe capturado para dejar su callback esperando el lock
de salida, cierra y reabre la captura, y verifica que el mensaje acaba solo
en el pipe original al drenarlo. Comprueba que
stdout/stderr siguen abiertos, que un `log()` concluido ya está en el archivo
y que una ruta de log symlink no altera su destino bajo actividad concurrente.
Pasaron además los verificadores de archivos de log, historial, escritor
nativo y nombres nativos. El fixture no demuestra todos los interleavings
del scheduler ni se ejecutó en un iPhone.

**Límite para integración:** `EagleDarkSwordKernelCacheCapture` y
`getbmhash()` siguen llamando al `globallogger` asociado al actor principal
desde un hilo de Prepare. Cambiarlos a un `Task` de MainActor eliminaría el
aviso del compilador, pero retrasaría la escritura al archivo y podría perder
el último diagnóstico ante un cierre abrupto. Un puente correcto necesita un
sink síncrono y serializado para archivo, con presentación UI en MainActor,
sin duplicar líneas ni abrir otra ruta insegura. Ese puente no forma parte
de este candidato y no se afirma que el diagnóstico concurrente esté resuelto.
