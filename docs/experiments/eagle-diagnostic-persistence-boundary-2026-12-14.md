# Gate de persistencia para el dueño único de diagnósticos

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-diagnostic-persistence-gate-2026-12-14`, desde `077db6d2`.
Este corte modifica solamente el candidato de laboratorio y sus fixtures. No
cambia el logger, Prepare, la compatibilidad ni la interfaz de producción.

## Resultado nuevo

El sink C del laboratorio ahora exige un dueño de proceso antes de abrir el
archivo. La primera instancia de `EagleDiagnosticLogger` proyectada reclama
ese dueño **antes** de intentar abrir `eagle.log`; la segunda recibe un aviso
observable y no puede escribir, capturar stdout/stderr, limpiar ni adoptar los
bytes pendientes del primero. El dueño persiste durante `stopcapture()` y
`reopen`, de modo que un log nativo sin host sigue llegando al mismo inode. La
identidad se representa por un token aleatorio no nulo y se compara bajo el
mutex que protege el sink. Es una exclusión de instancias dentro del proceso,
no una solución entre procesos.

Un proceso del fixture con `eagle.log` ocupado por un symlink acumuló una
línea nativa pendiente, mostró el estado pendiente y terminó con `_exit(77)`.
En el siguiente proceso se retiró el symlink y se abrió un archivo nuevo: la
línea anterior no apareció. Esta pérdida es inherente a la cola en memoria,
no una regresión introducida por el nuevo token. La prueba evita presentar
esa cola como evidencia recuperable tras una caída.

## Frontera exacta del producto actual

| Ruta real | Estado observado | Condición antes de integrar |
| --- | --- | --- |
| `EagleDiagnosticLogger.setuplogfile/appendtofile/clear/flushToDisk` | Apertura, escritura, sincronización y truncado usan `try?`; `clear` vacía la UI antes del truncado. Una apertura inicial fallida pierde líneas anteriores a `capture()`. | Propagar éxito, pendiente o fallo a la vista; conservar la UI si `clear` falla; recuperación segura y atómica con el sink único. |
| `darksword.m:pe_log` → callback → `EagleAccessManager.consumePrepareDiagnostics` | El escritor nativo guarda `(ds)` y el callback vuelve a llamar a `globallogger.log(batch)`, que escribe otra vez. | El callback debe proyectar solo la presentación; el sink nativo debe reportar fallo sin depender de ese callback. |
| `utils.m:utils_log_file` | Descriptor estático propio, sin callback, `write/fsync` sin comprobación. Un primer open fallido queda cacheado como `-1`. | Mismo sink y estado de error consultable desde Swift, incluso sin callback. |
| `EaglePrepareRunCoordinator` y `getbmhash`/kernelcache | Prepare entra desde un worker; hay llamadas directas a `globallogger.log`, además del puente asíncrono para mensajes DarkSword. | Un puente con reglas de actor explícitas debe escribir una sola vez en el sink y entregar la presentación por el actor principal; el orden del intento se debe fijar en un fixture de fuente real. |
| `LogsView` | `ShareLink(item: logsURL)` comparte el pathname calculado al abrir la vista. | Exportar una copia validada del inode dueño tras sincronizarlo, o rechazar la acción. Un estado “activo” del sink no valida el pathname ni garantiza que el destinatario recibirá el inode correcto. |

La prueba de reemplazo de nombre ya demuestra por qué `ShareLink` es un gate
separado: el sink conserva el inode original y deja intacto el nuevo ocupante
de `eagle.log`, pero la URL actual de la vista apunta al ocupante nuevo. El
fixture no ejecuta la hoja de compartir de iOS.

## Contrato necesario para promoción

1. Reclamar el dueño antes de cualquier mensaje nativo que pueda llegar a
   Prepare. Rechazar una segunda instancia sin que pueda rotar o limpiar el
   archivo del primero. El token no debe reciclarse durante el proceso.
2. Cada productor, incluidos stdout/stderr, DarkSword, `utils`, `getbmhash` y
   kernelcache, debe obtener de una sola API el resultado `persistido`,
   `pendiente` o `falló`. La UI debe observar el peor estado incluso si el
   productor no tiene callback. El progreso de Prepare no puede confundirse
   con la durabilidad del diagnóstico.
3. Antes de aceptar una cola volátil, registrar de forma duradera que puede
   faltar evidencia de ese intento. Tras un cierre inesperado, el siguiente
   arranque debe mostrar ese aviso hasta que el intento se reconcilie. El
   recibo debe tener identidad y sincronización verificadas; un simple
   `UserDefaults.set` no prueba durabilidad. Si ni el archivo ni el recibo se
   pueden guardar, el sink debe fallar de forma visible durante esa sesión y
   ofrecer otra salida de diagnóstico disponible. No hay garantía de
   recuperación de bytes si todo el almacenamiento falla antes de la caída.
4. La acción Compartir debe sincronizar, comprobar identidad del archivo,
   generar una instantánea propia y verificar el archivo exportado antes de
   presentarlo. Reemplazo del nombre, hardlink, cola pendiente, escritura
   parcial o instantánea incompleta deben rechazar Compartir con explicación.
   No basta con deshabilitar un `ShareLink` construido con la URL actual:
   existe una ventana entre la comprobación y la lectura por el sistema.
5. `clear` solo puede retirar mensajes visibles tras confirmación del sink;
   una falla de truncado o sincronización deja un aviso y la evidencia visible.
   `stop/reopen` debe conservar la identidad y no convertir una cola fallida
   en un archivo aparentemente íntegro.

El laboratorio verifica el punto 1 en las dos fases (archivo activo y apertura
inicial fallida) y reproduce la necesidad del punto 3. Los puntos 2, 4 y 5
siguen pendientes de integración completa y prueba de dispositivo. Por eso
este corte **no promueve** el sink al producto ni afirma que el log compartido
o la persistencia de Eagle estén corregidos.

## Reproducción

`python3 scripts/lab_diagnostic_single_sink_candidate.py` compila la fuente
real del logger Swift con transformaciones delimitadas, las funciones reales
extraídas de `darksword.m`/`utils.m` y el sink C de laboratorio. Prueba
rotación, captura, stdout/stderr, clear, stop/reopen, callback, reemplazo,
hardlink, fallo parcial, recuperación, cola acotada, dos dueños y terminación
de proceso. El stress C se ejecuta con AddressSanitizer y
UndefinedBehaviorSanitizer. El mismo script comprueba Swift y C/Objective-C
para iOS `arm64e`. Son pruebas locales; no ejecutan `ds_run()` ni iOS físico.

También pasaron `python3 scripts/verify_eagle_diagnostic_logger.py` y
`python3 scripts/verify_eagle_log_files.py` en este checkout. Estas pruebas
confirman que la fuente productiva sigue cumpliendo su contrato anterior; no
convierten el candidato en código de producción.

La compilación completa Release iOS sin firma (`ARCHS=arm64e`) terminó en
`BUILD SUCCEEDED`; `file` identifica el ejecutable como Mach-O arm64e. El
build conserva 33 advertencias de aislamiento en
`EagleDarkSwordPrepareEngine.swift` (llamadas desde contexto no aislado a
`globallogger` y `syskcpath`). No se generó IPA ni se ejecutó Prepare.
