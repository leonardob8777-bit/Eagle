# Puerta de archivo para resolver kernelcache

Rama aislada `experiment/eagle-kcache-resolve-gate`, basada en `49b11c29`.
Antes de este cambio, `resolvekernoffsets()` y `dlkcache()` podían enviar a XPF
un archivo existente sin comprobar que fuera regular. En particular,
`fileExistsAtPath` considera ausente un enlace simbólico colgante y podía
activar `grab_kernelcache` sobre esa ruta. La descarga escribía directamente
el nombre activo; un fallo o archivo truncado podía quedar allí.

`kernelcachefilepreflight()` abre sin seguir enlaces y comprueba que el nombre
y el descriptor correspondan al mismo archivo regular de un solo enlace, con
al menos seis bytes. Se usa antes de las entradas XPF de resolución,
verificación, `mac_proc_enforce` y arranque. El `iskcachevalid()` legado conserva
su requisito adicional IMG4 `30 84` para el flujo de recuperación que ya lo
exigía. La desensambladura de `libxpf.dylib` arm64e muestra que
`xpf_start_with_kernel_path` acepta directamente FAT (`CA FE BA BE`) y
Mach-O64 (`CF FA ED FE`), y pasa otros contenedores a `kdecompress`.
Por ello el preflight general no filtra el formato: XPF decide si puede
analizarlo. Tampoco impone un nuevo máximo a caches ya presentes; la
importación y captura mantienen su límite previo de 1 GiB.

La descarga directa preexistente se conserva. `dlkcache()` usa `lstat` para no
confundir un enlace colgante con una ruta ausente y comprueba el resultado
antes de llamar a XPF. Un archivo parcial que la biblioteca deje en la ruta
activa puede persistir y bloquear un reintento; no se borra por pathname sin
un recibo seguro, porque Documents puede cambiar desde Files/USB. El intento
de staging y rollback de esta rama se retiró después de la revisión: cerrar
el descriptor validado y hacer `rename` o `unlink` por pathname dejaba una
ventana para publicar o borrar un archivo sustituto.

Al publicar offsets, se invalida primero la identidad de preferencias y se
retiran `allprocoff` y `mac_proc_enforce_off` anteriores cuando no corresponden
al nuevo resultado. Un `allproc` anterior a la base del kernel se descarta.
Para `t1sz_boot`, un valor XPF ausente o mayor que 63 usa solo el fallback
conocido del SoC (0x11 para A16+/ciertos iPad, 0x19 para A15+ en iOS 18+).
Sin valor XPF ni fallback conocido, la resolución falla **antes** de escribir
preferencias. Así no se borra el PAC mask funcional del dispositivo. La
identidad actual se escribe al final. `NSUserDefaults` conserva las escrituras
por clave existentes; no hay transacción duradera entre archivo y preferencias.
Un override previo de `t1sz_boot` no tiene una marca que lo distinga de un
resultado XPF anterior: si el XPF actual no lo resuelve, prevalece el fallback
conocido o se rechaza la resolución. Un usuario que necesite un valor manual
debe revisarlo y volver a aplicarlo desde Modificar offsets después de Prepare.

## Pruebas

`verify_kernelcache_resolve_identity.py` compila y ejecuta los cuerpos nativos
reales de preflight, descarga, resolución y validación con XPF y red simulados.
Comprueba archivo corto, magic inválido solo para `iskcachevalid`, enlace
simbólico, enlace duro, FIFO,
directorio, ruta válida, archivo disperso de más de 1 GiB sin nueva exclusión,
identidad ausente, archivo descargado inválido, fallback del SoC, fallo sin
fallback, formatos FAT/Mach-O legados y limpieza de offsets opcionales viejos.
La prueba registra que una descarga directa fallida puede dejar el archivo
activo. `verify_kernelcache_startup_identity.py` ejecuta el preflight real
desde `init_offsets()`, incluidos identidad obsoleta, archivo corto y Mach-O
legado. Las pruebas cercanas de importación, publicación, exclusión
de operaciones, limpieza de preferencias y límite de captura también pasaron.
La compilación iOS Release `arm64e` sin firma se comprueba por separado.

## Límite que sigue abierto

El prefijo IMG4 y el resultado de XPF **no prueban** modelo, board, build ni
integridad del contenido. `runtimeidentity()` describe el dispositivo actual,
pero no coteja la imagen descargada o importada con él. Los headers XPF
exponen cadenas de versión, sin contrato aquí que demuestre una relación
unívoca con `kern.osversion` y board. No se debe publicar una compatibilidad
nueva basándose en esta puerta. Además, XPF abre la ruta después de cerrar el
descriptor de preflight; la exclusión de operaciones de Eagle no impide cambios
externos en esa ventana. El preflight tampoco valida la estructura completa:
un archivo malformado de tamaño suficiente aún llega al parser de XPF. No se
introduce un máximo para caches legados sin conocer sus tamaños válidos; XPF
puede mapear un archivo grande. La biblioteca de descarga incluida obtiene el archivo
completo como `NSData` y escribe la ruta activa sin recibo; no hay límite previo
del pico de RAM ni de bytes de red/almacenamiento. Persisten los riesgos de
vnode y backup de la captura automática descritos en
[la auditoría de ABI y alternativas](eagle-kcache-vnode-abi-and-alternative-2026-12-14.md).

**Actualización posterior del 14 de diciembre:** el
[corte sin descarga implícita](eagle-kcache-no-implicit-download-2026-12-14.md)
retiró la llamada de `dlkcache()` a `grab_kernelcache` cuando falta el nombre
activo. Los párrafos anteriores describen la base auditada antes de ese corte.
La revisión posterior retiró además la biblioteca del enlace y del bundle,
conservando `libxpf`; no se añadió un nuevo descargador.
