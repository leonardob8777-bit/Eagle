# Aislamiento de rutas y diagnóstico de Prepare

Rama aislada `experiment/eagle-logger-concurrency-next-2026-12-14`, desde
`32239e2b`. Este corte solo declara `nonisolated` la resolución de la ruta
propia `eagleKernelCachePath()`. Esa función construye una URL del contenedor,
sin UI, logger ni estado nativo mutable; ya se invocaba desde el worker
reservado de captura. No cambia la ruta resultante ni los archivos escritos.

En el build Release arm64e de la base se contaron 34 advertencias únicas en
`EagleDarkSwordPrepareEngine.swift`: 16 referencias a `globallogger` y sus
16 llamadas a `log`, una llamada a `syskcpath()` y una a
`eagleKernelCachePath()`. La anotación elimina únicamente esta última. El
resto indica una frontera real: el proyecto aísla por defecto en MainActor,
mientras `EagleKernelCacheCaptureAccess` ejecuta la captura sin ese actor.

`syskcpath()` llama a `getbmhash()`, que registra cada resultado mediante
`globallogger.log()`. No se marcó `nonisolated` esa cadena. El logger actual
escribe al archivo antes de retornar y encola la actualización visual al
actor principal. Enviar toda la llamada a MainActor aplazaría ese intento de
escritura; marcar el global `nonisolated(unsafe)` ocultaría el aviso sin
proteger el estado de UI. Las ramas previas
`experiment/eagle-diagnostic-actor-sink-2026-12-14` y
`experiment/eagle-diagnostic-shared-sink-2026-12-14` ya probaron que un segundo
descriptor puede dividir el historial entre inodes o duplicar líneas. No se
repitió esa implementación.

## Puerta para el resto

Un solo núcleo de E/S sincronizado debe poseer el archivo, su inode, apertura,
rotación, `clear`, `capture`, `stopcapture`, reapertura y `flush`. Prepare y el
logger visible deben recibir la misma instancia. El método del worker debe
intentar escribir antes de retornar y entregar la línea a la UI sin repetir
la escritura. `getbmhash` debe recibir esa capacidad segura. Las pruebas han
de competir append con clear/cierre/reapertura y sustitución de pathname,
incluyendo fallo de disco, symlink, stdout bloqueado y MainActor ocupado.
Hasta entonces no se puede afirmar que el aviso del logger está resuelto.

Pasaron `verify_kernelcache_engine_capability.py`,
`verify_boot_manifest_hash.py` y `verify_eagle_diagnostic_logger.py`. La
compilación Release iOS arm64e sin firma terminó con éxito; `file` identificó
el ejecutable Mach-O arm64e. El recuento de advertencias únicas bajó de 34 a
33, conservando las 32 del logger y la de `syskcpath()`. Ninguna de estas
pruebas ejecuta Prepare en un iPhone. No se generó IPA.
