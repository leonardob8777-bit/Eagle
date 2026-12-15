# Identidad del log al reanudar la captura

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-logger-product-gate-2026-12-14`, desde `5289ce42`.
Este corte no genera IPA ni ejecuta Prepare en un dispositivo.

## Hallazgo y cambio acotado

`EagleDiagnosticLogger.stopcapture()` cierra su descriptor. Antes de este
cambio, `capture()` y `clear()` volvían a abrir cualquier archivo regular
llamado `eagle.log`. En un fixture con el logger productivo, renombrar su log
después de `stopcapture()` y crear un archivo regular ajeno con el nombre
original hacía que `clear()` lo truncara. La prueba previa al cambio terminó
en el aserto `stop/reopen adopted or truncated a replaced log pathname`.

Ahora la instancia fija `st_dev` y `st_ino` del descriptor que abrió al
iniciarse. La reapertura tras `stopcapture()` solo acepta ese inode y comprueba
que el nombre todavía designa el mismo archivo regular con un enlace. Si la
apertura inicial nunca tuvo éxito, la primera recuperación crea
`eagle.log` con `O_EXCL`; no adopta un archivo regular que aparezca después.
La rotación legítima sigue realizándose una vez al inicio antes de fijar el
inode. `clear()` sigue truncando el descriptor de la instancia, sin sustituir
el nombre. No se añadió un segundo escritor ni un descriptor persistente.

## Evidencia local

`python3 scripts/verify_diagnostic_reopen_identity.py` compila la fuente
productiva del logger y prueba:

- Rotación del log previo y reapertura del mismo inode tras `stopcapture()`.
- Escritura síncrona desde un worker con MainActor bloqueado; 80 append
  concurrentes con `clear()` y un registro final completo.
- Rechazo del archivo regular sustituto sin truncarlo, más reapertura al
  restaurar el inode original.
- Fallo inicial por symlink, rechazo de un archivo regular aparecido después,
  recuperación por creación exclusiva cuando el nombre vuelve a estar libre,
  y rechazo posterior de otro sustituto.

`python3 scripts/verify_eagle_diagnostic_logger.py` pasó su proyección de
fuente revisada y sus pruebas de UI, filtros, Unicode, rotación, captura de
stdout/stderr, parada/reapertura, competencia de ciclo y salida bloqueada.
La proyección fija con digest las tres funciones cambiadas y exige igualdad
del resto de la fuente. Estas pruebas son locales de macOS y compilación de
servicio iPhoneOS; no prueban ejecución de Prepare en iPhone.

También pasaron `verify_eagle_native_names.py` y
`verify_eagle_log_files.py`. La compilación completa Release iOS sin firma con
`ARCHS=arm64e` terminó en `BUILD SUCCEEDED`; `file` identificó el ejecutable
como Mach-O arm64e. El build conserva 33 advertencias únicas en
`EagleDarkSwordPrepareEngine.swift`, sin reducción atribuible a este cambio.

El mismo script de reapertura también compila
`EagleNativeLogNames.h` en un fixture C. Observó que
`EagleOpenNativeLogFile()` acepta un archivo regular sustituto cuando se
invoca por primera vez después del reemplazo. `darksword.m` y `utils.m`
mantienen cada uno su descriptor estático abierto mediante ese helper. Por
tanto, fijar el inode del logger Swift **no demuestra** que todos los
escritores productivos compartan siempre un inode. El fixture caracteriza el
helper real; no invoca DarkSword ni `utils.m` en un dispositivo.

## Puerta de migración pendiente

Siguen las 32 advertencias de aislamiento por `globallogger.log()` desde el
worker de Prepare y una de `syskcpath()`. El
[laboratorio de núcleo único](eagle-diagnostic-single-sink-lab-2026-12-14.md)
todavía no modela stdout/stderr, rotación, `@Published`, filtros y todo el
ciclo del logger. La migración debe dar a Swift y a los dos escritores nativos
una misma capacidad de escritura y conservar la entrega visual sin duplicar
líneas. No basta con silenciar los avisos de actor.

`stopcapture()` aún ignora los errores de `FileHandle.close()`. Si `close`
informa un error, su efecto sobre el descriptor puede ser ambiguo; no se ha
probado una política que garantice un solo descriptor ante ese fallo. Además,
un rename externo después de comprobar el nombre puede mover el inode
propio antes de la escritura; el registro puede quedar en el archivo movido.
La ruta actual no informa al usuario si pierde persistencia por un fallo de
archivo. Estos casos deben resolverse antes de declarar un dueño único del
historial. La validación física de la captura y restauración sigue pendiente.

La búsqueda de llamadores en `EagleSources` solo encontró la definición de
`stopcapture()`, sin una llamada de producción: el caso stop/reopen queda
cubierto como defensa y contrato futuro, no como regresión visible confirmada
en la app actual. El pin `dev+ino` tampoco es una identidad permanente si un
actor elimina el archivo y el sistema reutiliza ese inode (ABA); hace falta
un propietario de descriptor/archivo para cerrar esa posibilidad y unificar
los escritores nativos.
