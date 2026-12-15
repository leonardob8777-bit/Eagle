# Retención del helper PAC si falla su cierre

Fecha: 15 de diciembre de 2026. Rama aislada:
`experiment/eagle-pac-helper-failure-20261215`.

## Fallo reproducido

`remotepac` ejecutaba `thread_terminate(pacthread)` sin comprobar el resultado.
Incluso si devolvía error, destruía el puerto de excepción y liberaba la pila
local de 16 KiB. El hilo auxiliar podía seguir ejecutándose sobre memoria
liberada. La ruta de éxito también devolvía el valor de firma recibido antes
de ese cierre fallido. El fixture anterior reproducía ambos hechos.

## Cambio y límite

`remotepac` serializa sus llamadas con un mutex. Si falla la terminación,
conserva el hilo, su puerto de excepción y la pila en un registro estático;
devuelve `0` y todas las llamadas siguientes del proceso devuelven `0` antes
de crear otro helper. La retención queda limitada a **un** helper incierto por
proceso (16 KiB de pila, un puerto de hilo y uno de excepción). Los 1024
reintentos inyectados no crean otro helper ni liberan sus recursos.

Si la terminación se confirma pero falla la destrucción del puerto, la pila
se libera, el puerto queda retenido y también se detienen las firmas nuevas.
La ruta sin errores conserva la firma y libera la pila y el puerto como antes.
Este cambio no intenta terminar de nuevo un hilo incierto ni reutilizar el
puerto. No puede convertir un error de `thread_terminate` en prueba de que el
hilo terminó; necesita observación física para revisar esa semántica.

`python3 scripts/characterize_pac_helper_lifetime.py --production-gate`
compila los cuerpos reales y comprueba fallo de terminación antes y después
de recibir una firma, fallo de espera, fallo de destrucción, dos llamadas
concurrentes, reintentos y éxito normal. `verify_pac_helper_allocation.py`
comprueba la asignación temprana y compila ese cuerpo para iOS arm64e.

El resultado `0` aún llega a `RemoteCall.signState`, cuyo contrato `void`
puede sustituir una firma fallida por PC/LR crudos. La puerta independiente
`characterize_pac_threadsetstate_failures.py --production-gate` permanece
roja. El resultado de `waitexc` tampoco conserva un recibo de propiedad del
derecho de respuesta send-once cuando la limpieza queda incierta: el hilo
remoto puede seguir bloqueado. Resolverlo requiere el contrato de excepción
por sesión, no un segundo intento de `thread_terminate`. Tampoco hay recibo
físico de respuesta de excepción o Restore. Por ello, el guard de vida útil
no certifica el motor completo ni habilita nuevas versiones de iOS.
