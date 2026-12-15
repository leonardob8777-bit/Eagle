# Reserva nativa para operaciones VFS del adaptador DarkSword

Base: `6146ca22` de `integration/eagle-stability-2026-12-13`. Rama aislada:
`experiment/eagle-vfs-native-lease-2026-12-15`.

## Riesgo y cambio

El navegador de archivos captura un `EagleFileBrowserReadSnapshot` en el hilo
principal y realiza lecturas VFS en un worker. El adaptador DarkSword protegía
sus métodos VFS con `EagleVFSOperationGate`, que serializa llamadas VFS entre
sí, pero no participa en la reserva nativa que antecede a Prepare. Una lectura
ya en curso podía coexistir con `ds_run` mientras éste reinicia el KRW global.
El fixture del adaptador anterior reprodujo que Prepare obtenía la reserva
durante una lectura nativa retenida.

`listDirectory`, `readFile`, `readFileChunk`, `fileSize`, `writeFile`,
`overwriteFile` y `zeroFile` ahora comienzan con
`eagle_rc_lease_begin_operation` antes de tomar el lock VFS y liberan con
`defer`. Una llamada denegada no entra a VFS y devuelve el fallo que ya usa
cada API (`.failed(-1)`, `nil`, `-1` o `false`). Si una operación VFS está activa,
`eagle_rc_lease_try_prepare` no admite un Prepare simultáneo. El lock VFS
conserva su serialización y el contador de mutaciones no cambia por una
operación rechazada antes de tocar código nativo.

Los siete métodos no se invocan unos a otros en Swift; `readFile` llama a
`vfs_filesize` y `vfs_read` directamente dentro de una única reserva. Los
métodos de configuración de callbacks, `initializeVFS`, `verifyVFS` y la
entrada nativa de Prepare no se modificaron. La inicialización VFS ya está
separada de Prepare por `EagleKernelCacheOperation`, las marcas
`vfsrunning`/`sbxrunning` y `EaglePrepareStartCoordinator`. Este corte tampoco
cambia la admisión de versiones o dispositivos, los offsets, ni el algoritmo
nativo VFS.

## Pruebas

`verify_vfs_native_lease.py` extrae los siete métodos reales y los ejecuta
contra una reserva simulada. El adaptador anterior permite Prepare mientras
una lectura VFS está retenida; el nuevo lo rechaza. El fixture comprueba los
siete retornos ocupados, que ninguna operación nativa ni mutación se inicia
en ese caso, los resultados existentes de éxito/fallo, la devolución
equilibrada y que las funciones de configuración de Prepare conservan su
código. Pasaron además `verify_prepare_cleanup.py` normal y de laboratorio,
`verify_vfs_operation_gate.py`, `verify_eagle_native_remote_lease.py`,
`verify_prepare_engine_components.py`, `verify_file_reader.py`,
`verify_directory_store.py`, `verify_file_content_access.py`,
`verify_file_manager_access.py`, `verify_file_content_bindings.py` y
`verify_eagle_engine_native_boundary.py`. La compilación Release iOS sin
firma terminó con código 0 y produjo un ejecutable Mach-O `arm64e`; el log
no contiene advertencias ni errores de compilación.

## Límite de independencia

La reserva evita el solapamiento de los métodos inscritos. No da al KRW una
identidad por intento ni un cierre verificable. Un snapshot del navegador
capturado antes de Prepare conserva `isVFSReady`; si su worker comienza tras
un Prepare ya terminado, todavía puede leer la sesión nueva sin detectar que
el snapshot es antiguo. Ese caso requiere una generación de sesión visible
para el worker y rechazo antes y después de cada lectura, en un corte
separado. Las dos closures de lectura de `EagleFileContentServices.live`
todavía llaman directamente a `vfs_filesize`/`vfs_read` fuera del adaptador;
`FileView.save` usa actualmente esa instancia para escribir: la ruta llama
`writeOutside` y no esas dos closures para verificar ni hacer readback; el
`load()` posterior usa `EagleFileBrowserContentAccess` y el adaptador. Esas
closures directas deben migrar antes de llamar completo al límite VFS. La
configuración privada `DISABLE_REMOTECALL` no reserva Prepare en el gate nativo
y no obtiene esta exclusión. Permanecen 378 referencias `ds_*` en 13 archivos fuera del
adaptador y los recursos globales DarkSword. No se ha comprobado ejecución
del exploit, Apply o Restore en un dispositivo por este fixture.
