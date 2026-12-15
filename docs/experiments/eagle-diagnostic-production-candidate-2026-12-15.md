# Candidato productivo de diagnóstico con un dueño

Fecha: 15 de diciembre de 2026. Rama aislada
`experiment/eagle-diagnostic-next-cut-20261215`, desde `444f04bb`.
No se modificó `main`, no se instaló la app y no se generó IPA.

## Contrato implementado

`EagleDiagnosticLogger` reclama un único sink C por proceso. Swift,
`pe_log` y `utils_log_file` escriben a ese mismo descriptor; los escritores
nativos ya no abren `eagle.log` por su cuenta. El callback DarkSword conserva
la entrega a `logHistory` y a la UI, sin añadir una segunda copia al archivo.
`getbmhash` y el puente de Prepare conservan su ruta `nonisolated` al logger.

El sink duplica el descriptor abierto por Swift y fija dispositivo, inode y
pathname. Antes de cada escritura comprueba que el descriptor sea un archivo
regular con un enlace y que `eagle.log` todavía nombre ese inode. Si el nombre
cambia, rechaza la línea y entra en cuarentena en vez de escribir en el
ocupante nuevo o en un inode huérfano. El estado visible distingue archivo
activo, cola pendiente, fallo y cambio de nombre. `clearWithResult()` solo
borra cuando hay archivo propio y nombre verificado; un fallo conserva los
mensajes visibles. `stopcapture()` restaura stdout/stderr y mantiene abierto
el dueño del archivo durante la vida del proceso. Esta política evita un
`close()` ambiguo en cada pausa; el sistema cierra ambos descriptores al
terminar el proceso.

Antes de una apertura segura, se acumulan hasta 64 KiB en memoria. La rotación
trunca el nuevo archivo **antes** de descargar esa cola. Si una escritura
parcial, el límite de cola o `fsync` falla, el sink queda en cuarentena. Clear
sin archivo propio rechaza la operación y conserva la cola y la UI.

La lectura inicial de `eagle.log` fija dispositivo e inode mediante el FD
abierto. La apertura posterior exige esa identidad antes de instalar el sink
y truncar. Si el archivo estaba ausente, solo se crea con `O_EXCL`; si aparece
otro archivo mientras tanto, queda intacto y el aviso de persistencia sigue
visible. Si la instalación falla antes de que el sink tome posesión, Swift
cierra el `FileHandle`, conserva la identidad y el reset de sesión pendientes
y permite hasta tres intentos de instalación sobre el mismo inode. Un fallo
parcial del sink queda en cuarentena y no se reintenta.

Compartir crea una copia privada del inode fijado. El sink comprueba origen y
destino, fija la longitud y libera su mutex antes de copiar hasta 64 MiB; un
append nativo puede continuar. Clear devuelve `EBUSY` durante la copia. La
exportación vuelve a leer el prefijo y revalida inode, tamaño y pathname antes
de presentarse. Una ruta sustituida, symlink, FIFO, enlace duro, fallo o copia
parcial se rechazan. `LogsView` elimina el archivo temporal al terminar la hoja
o si la vista desaparece antes de que acabe la tarea. Los avisos visibles y
el error de exportación tienen texto en inglés, español, chino simplificado,
ruso y vietnamita.

## Evidencia local

`python3 scripts/verify_eagle_diagnostic_single_owner.py` pasó con logger
Swift productivo, puente real de Prepare, `getbmhash`, escritores extraídos de
las funciones nativas productivas y el C productivo con inyección de fallos
solo en el fixture. Cubre rotación, nativo antes de crear el logger,
stdout/stderr, callback, parada/reapertura, nativo sin host, reemplazo antes
de append/Clear, enlaces, cola pendiente, fallo parcial, recuperación y
segunda instancia. Cubre exportación normal, sustitución/symlink/FIFO/enlace
duro, archivo grande, fallo de escritura, append y Clear concurrentes, y
sustitución durante la copia. El fixture confirmó que el append nativo termina
mientras el snapshot está pausado, que Clear se rechaza y que el prefijo
exportado no incluye el append posterior.

La segunda revisión añadió swaps deterministas entre la lectura y la
apertura, tanto con archivo previo como con ruta inicialmente ausente; ninguno
truncó o adoptó el ocupante nuevo. Un `EMFILE` inyectado al instalar confirmó
cierre del `FileHandle`, descarga única de la cola y rotación conservada en el
reintento. Si se sustituyó la ruta antes del reintento, la cola quedó pendiente
sin tocar los dos inodes. Tres fallos inyectados verificaron el límite de intentos
y la conservación de evidencia. El gate productivo volvió a ejecutar los
escenarios de directorio y archivo sin permiso como `eagle.log`, además de los
escritores Swift/nativos/captura compartidos; el gate histórico volvió a
ejecutar sus tres equivalentes originales.

También pasaron `verify_eagle_native_names.py` sin cambiar sus pins de
`sbx.m` ni `RemoteCall.m`; `verify_eagle_native_log_file.py`,
`verify_eagle_log_files.py`, `verify_eagle_diagnostic_logger.py`,
`verify_prepare_actor_boundary.py`, `verify_eagle_localization.py` y
`verify_eagle_vietnamese.py`. Las pruebas históricas de los dos escritores
siguen disponibles fijadas a `444f04bb`; el gate nuevo comprueba el producto.
`verify_eagle_log_files.py` conserva la comparación de archivo nativo entero
fuera de los tres métodos de escritura revisados y ejecuta las pruebas de
historial y reportes. No se cambió el hash de `RemoteCall.m`.

`xcodebuild -quiet` Debug para iOS arm64e, con firma desactivada y DerivedData
aislado, terminó con código 0 para la primera revisión (`4922eae6`), sin
`error:` ni `warning:` y sin advertencia de aislamiento para `Task.detached`
de Share. La segunda revisión (`f1ae1be1`) terminó también un build Debug
incremental iOS arm64e con código 0 y DerivedData aislado; el log solo incluye
un aviso informativo de `IDERunDestination`, sin `error:` ni `warning:`.
La compilación Release de este candidato no se ejecutó en esta rama.

## Límites y decisión

La cola inicial es volátil: si el proceso termina antes de una apertura segura,
los bytes pendientes no sobreviven. Eagle muestra esa condición mientras la
app está abierta, pero no puede reconstruirla tras una caída. Las líneas
Swift aún usan la cadencia de `fsync` existente (hasta un segundo), mientras
los escritores nativos sincronizan cada línea. Exportar archivos mayores de
64 MiB se rechaza con un mensaje y sigue disponible copiar los mensajes
visibles. Una mutación externa del mismo inode exactamente después de la
segunda lectura de verificación no se puede impedir sin una instantánea del
sistema de archivos. La comprobación pre/post de Clear tampoco bloquea a un
actor externo que renombre y restaure el pathname en el mismo instante; sí
evita escribir o truncar el ocupante nuevo.

**Candidato para revisión independiente, no para IPA.** La compilación y las
pruebas de proceso temporal no prueban la UI, los tiempos de E/S durante
Prepare ni la persistencia/restauración en un iPhone físico con iOS 18 o 26.
Antes de integrar, revisar el diff de `darksword.m` y `utils.m`, confirmar
los límites anteriores y realizar la prueba física de la hoja de compartir,
Clear y Prepare con un log grande.
