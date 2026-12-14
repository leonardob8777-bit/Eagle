# Limpieza acotada de la caché local de RemoteCall

Rama aislada `experiment/eagle-remotecall-cache-teardown`, creada desde la
integración que ya libera un mapeo nuevo cuando los 100 huecos de la caché
están ocupados. Este cambio no modifica esa ruta, la selección de motor,
Prepare, ni la restauración de hilos o puertos.

Cada entrada aceptada por la caché posee un mapeo local creado por
`vmmapremotepage`. Antes, `destroyRemoteCall` podía cerrar una sesión sana sin
desmapearlo. Ahora recorre únicamente las entradas usadas cuando el cierre
ya tiene resultado limpio y `_remoteCallDepth == 0`. `remoteRead:`,
`remote_write:` y `destroyRemoteCall` comparten `@synchronized(self)`; una
lectura que posee el bloqueo termina antes del barrido. Un lector que llega
después encuentra `_destroyed` y devuelve fallo. Las sesiones en cuarentena
conservan los mapeos junto a sus otros recursos nativos.

`scripts/verify_remote_call_cache_teardown.py` extrae el helper nativo real
y lo ejecuta con AddressSanitizer y UndefinedBehaviorSanitizer. Comprueba
liberación e idempotencia, y que un fallo de `mach_vm_deallocate` conserve la
entrada afectada sin liberar dos veces las demás. La prueba existente
`verify_remote_call_destroy_idempotent.py` ejecuta el método real con un
helper instrumentado: confirma un barrido tras cierre limpio y ninguno en
cuarentena o con llamada anidada. Las pruebas de teardown y nombres nativos,
y una compilación iOS arm64e sin firma, son puertas adicionales.

Un fallo de desmapeo se registra pero no cambia el resultado del cierre
remoto. Como `_destroyed` es persistente, esa entrada no se reintenta en esa
instancia; puede quedar una fuga local. Las sesiones en cuarentena también
retienen hasta 100 mapeos deliberadamente. Los fixtures no ejecutan
RemoteCall real en un iPhone; el efecto y la vida de los hilos siguen
pendientes de pruebas físicas.
