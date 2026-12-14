# Caché llena de RemoteCall

`RemoteCall` conserva hasta 100 páginas remotas mapeadas localmente. Al pedir
otra página cuando la caché ya estaba llena, `vmmapremotepage` creaba el
mapeo, `putShmemInCache:` lo rechazaba y `get_shmemForPage:` perdía su
dirección. Cada nuevo intento podía dejar otra región local sin liberar.

La corrección desmapea solamente la región nueva que no entró en la caché.
Conserva el resultado anterior de `remoteRead:` y `remote_write:` en ese caso:
ambos devuelven fallo. No cambia la vida de las páginas aceptadas, el cierre
de sesión, la cuarentena ni la selección de motor. La rama parte de la
integración que ya libera el puerto Mach del named entry tras mapearlo.

`scripts/verify_remote_call_cache_full_release.py` compila y ejecuta los tres
métodos de caché reales con AddressSanitizer y UndefinedBehaviorSanitizer.
Comprueba aciertos, nueve rechazos consecutivos sin mapeos retenidos y fallo
de `vmmapremotepage`. Pasaron también los fixtures de cierre y teardown.
El build iOS arm64e y la ejecución en iPhone se registran aparte; estos
fixtures no prueban una operación RemoteCall real.

La caché todavía retiene hasta 100 mapeos durante una sesión y no los libera
al cerrarla. Esa limpieza requiere una revisión distinta de la vida de la
sesión, especialmente si queda en cuarentena. La rama de laboratorio
`experiment/eagle-remotecall-shmem` estudia esa posibilidad sin cambiar la
ruta integrada.
