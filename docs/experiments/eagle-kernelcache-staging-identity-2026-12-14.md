# Identidad del staging de kernelcache

La captura automática y la importación manual comparten
`EagleKernelCachePublication.publishWithReceipt`. Antes, el `defer` retiraba
incondicionalmente la ruta temporal tras cerrar el descriptor. Si otra
operación movía el archivo recién creado y ocupaba su nombre antes de que
fallara la captura, esa limpieza borraba al ocupante nuevo.

Ahora se toma `device` e `inode` del descriptor inmediatamente después de
`O_EXCL` y solo se retira un archivo regular directo, de enlace único, que
todavía coincide. Si falla `fstat` antes de obtener esa identidad, se conserva
el temporal para el restablecimiento explícito: borrar una ruta sin recibo de
propiedad sería inseguro. La ventana POSIX entre `lstat` y `unlink` permanece;
el nombre es un UUID aleatorio en almacenamiento privado de la app.

`verify_kernelcache_publication.py` mueve el archivo temporal mientras su
descriptor permanece abierto, escribe otro archivo con el mismo nombre y
fuerza un fallo. El código nuevo conserva ambos; la versión anterior falla
esa prueba. Otra inyección crea un hardlink del staging y confirma que la
limpieza automática conserva las dos rutas. También pasaron las pruebas de
límite de captura e importación manual.

Este cambio solo protege la limpieza de archivos. No retiene los vnodes de
origen y destino, no verifica la escritura de `v_data` ni convierte la captura
nativa en una transacción segura por build. Prepare y su efecto real siguen
pendientes de las pruebas nativas y físicas descritas en
`eagle-native-recovery-to-physical-gate-2026-12-13.md`.

## Fallback de búsqueda de vnode

`vn_fileredirect` intenta primero abrir cada ruta directamente. Si falla,
recorre el namecache usando `off_vnode_v_ncchildren_tqh_first` y
`off_vnode_v_name`. Antes no comprobaba que esos dos offsets existieran antes
de la lectura. Ahora el fallback se detiene con `false` cuando falta uno; la
apertura directa permanece disponible. `verify_kernelcache_vnode_lookup.py`
cubre ambas ausencias y confirma que no ocurre I/O de kernel en esos casos.
Un offset distinto de cero todavía no demuestra su validez para una build.
