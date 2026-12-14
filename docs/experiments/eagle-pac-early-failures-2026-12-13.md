# Fallos tempranos del firmador PAC

Rama aislada: `experiment/eagle-pac-allocation-safety`, basada en `b61fbf85`.
La ruta `remotepac` creaba un hilo y después llamaba a `malloc(0x4000)` seguido
de `memset` sin comprobar la asignación. Bajo presión de memoria, un `NULL`
cerraría Eagle y dejaría el hilo auxiliar sin limpieza. Ahora el fallo solicita
terminar el hilo y devuelve cero antes de crear un puerto de excepción o
escribir el estado del hilo.

Dos fallos aún más tempranos, gadget PAC ausente y `thread_create` fallido,
devolvían `UINT64_MAX`. Los consumidores directos de RemoteCall comprobaban
solo cero y podían usar ese valor como un puntero firmado. Esos fallos devuelven
ahora cero, y los tres consumidores rechazan expresamente cero y `UINT64_MAX`
antes de entregar el puntero a una llamada remota. `wake_up_daemon` tampoco
instala un bloque XPC con un resultado PAC inválido: obtiene la firma antes
de crear la conexión y termina sin mutación remota si no la consigue.

`verify_pac_helper_allocation.py` extrae las funciones nativas reales y prueba
gadget ausente, creación de hilo fallida, asignación fallida y éxito con
limpieza de hilo, puerto y memoria. También comprueba las guardias de los
cuatro consumidores directos. Esto no ejecuta `RemoteCall` ni prueba PAC en un
iPhone.

Pasaron el fixture, `verify_eagle_native_names.py`, el límite de llamadas
DarkSword y la compilación Release iOS `arm64e` sin firma sobre el diff final.
No se generó IPA.

Esta revisión no cambia la firma válida, el manejo de timeout ni la política
de restauración del hilo. Sigue pendiente una transacción PAC completa que
propague fallos inciertos de `threadsetstate`, compruebe terminación real del
hilo auxiliar y evite que `signState` continúe con PC/LR sin firma. La ruta
XPC general también necesita validación física de su operación y limpieza.
