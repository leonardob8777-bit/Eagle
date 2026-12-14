# Excepción Mach descartable para la obligación PAC 3

Base: `56a95cae`. Esta rama no modifica `RemoteCall.m`, `pac.m` ni `exc.m`,
no genera IPA y no conecta el candidato de firma al motor activo.

## Alcance y resultado observado

La obligación 3 del [inventario de ocho llamadores](eagle-pac-eight-callsite-obligations-2026-12-14.md)
es el aparcado tras un fallo de llamada en la entrada (`RemoteCall.m:1080-1104`).
La excepción ya está recibida en `exc2`; en iOS 16 temporal, `signState`
debe firmar PC y LR para el marcador antes de `statereply`. El código actual
no distingue un fallo PC/LR y puede responder con direcciones crudas.

`python3 scripts/verify_pac_disposable_exception.py` compiló el **`exc.m`
real de Eagle** y ejecutó dos procesos macOS arm64 descartables, uno con
fallo PC inyectado y otro con fallo LR. Cada proceso instaló un puerto de
excepción solo en su propio hilo, ejecutó `brk`, recibió un mensaje
`mach_exception_raise_state` (`msgh_id=2406`, tamaño 336) usando `waitexc`,
retuvo la copia íntegra de `excmsg` y un único derecho send-once, e impidió
publicar un candidato parcial. Antes de la respuesta el hilo seguía detenido.
La ampliación de esta rama hizo fallar primero el `statereply` real con un
destino nulo en una copia del mensaje: el hilo continuó detenido, el recibo
conservó el mensaje y el derecho send-once seguía vivo. Después, `statereply`
envió una sola respuesta al destino correcto; el segundo intento falló porque
se consumió el derecho. El hilo reanudó en una etiqueta local conocida y terminó.
Ambos modos pasaron en macOS 26.6.1 (25G76). Un proceso que se quede detenido
tiene un límite externo de 10 segundos.

La etiqueta después de `brk` es una continuación **exclusiva del fixture**.
Reenviar el PC original repetiría la trampa. La prueba usa un inyector de
fallos, no ejecuta `signState` ni firma direcciones arm64e. Tampoco toca
SpringBoard. Por tanto, el resultado valida la propiedad local del mensaje,
la respuesta Mach y una reanudación controlada en este Mac, pero **no**
demuestra que exista un rollback seguro para la obligación 3 en iOS.

## Puerta que sigue bloqueada

`EXCEPTION_STATE` entrega estado de CPU pero no identidad de hilo dentro del
mensaje. El fixture conoce su único hilo por construcción; `RemoteCall` debe
demostrar por otro recibo que `exc2`, el hilo remoto, el marcador y el puerto
pertenecen a la misma generación. El estado previo de una llamada remota y
los recursos del helper PAC tampoco se reproducen aquí.

Antes de conectar un rechazo PAC de producción hacen falta: (1) una
continuación o restauración válida firmada con las claves y flags del hilo
objetivo, para PC y LR por separado; (2) respuesta y confirmación de
reanudación/restauración del hilo remoto; (3) manejo de otros fallos de envío,
timeout,
identidad cambiada y cierre repetido conservando el derecho y los recursos
hasta un resultado definitivo; (4) prueba física por build/dispositivo.
Hasta tener eso, conservar la ruta comunitaria y no presentar este fixture
como compatibilidad iOS 26.

Referencias primarias: [XNU exception.c](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/exception.c)
envía `mach_exception_raise_state` para `EXCEPTION_STATE` y aplica el estado
devuelto solo después de éxito; [XNU Mach message.h](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/message.h)
define `MACH_MSG_TYPE_MOVE_SEND_ONCE` como transferencia de un derecho
send-once. La observación del proceso, no esas fuentes, verifica el tamaño e
ID concretos del mensaje en este Mac.
