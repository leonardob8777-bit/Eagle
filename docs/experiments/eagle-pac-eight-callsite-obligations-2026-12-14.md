# Ocho obligaciones de respuesta PAC en RemoteCall

Base de lectura: `9f2ff706`, archivo
`EagleSources/kexploit/TaskRop/RemoteCall.m`. Esta rama de laboratorio no cambia
el motor activo. Complementa la [caracterización de fallos](eagle-pac-signstate-recovery-gate-2026-12-13.md)
con el estado que cada llamador ya ha modificado **antes** de pedir la firma y
con los derechos que debe conservar si la firma falla.

`waitexc` recibe un `excmsg` que incluye el estado de hilo y el encabezado Mach
(`TaskRop/exc.h:15-26`). `statereply` usa el puerto remoto de ese encabezado y
envía una respuesta con `MACH_MSG_TYPE_MOVE_SEND_ONCE`
(`TaskRop/exc.m:49-74`). Un retorno local de `signState` no es una respuesta a
esa excepción. Ninguno de los ocho sitios tiene hoy un recibo persistente de
mensaje, puerto e identidad del hilo.

| Sitio y ruta | Mutación anterior a `signState` | Excepción pendiente y respuesta actual | Obligación si PC o LR no se firma |
| --- | --- | --- | --- |
| 1. `RemoteCall.m:835-874`, llamada desde excepción ya recibida | Puede escribir argumentos extra en la pila remota (`852-856`) y sustituye `x0…x7` en `exc->threadState` (`859-860`). | El mensaje lo aporta el llamador; `statereply(exc, …)` está en `868`. Solo LiveContainer comprueba punteros crudos en `862-865`, pero su retorno deja la excepción pendiente. | Guardar copia **previa** de estado y de cualquier palabra de pila cambiada, identidad del hilo, mensaje y derecho de respuesta; no perder el mensaje si se rechaza la firma. No hay respuesta alternativa demostrada. |
| 2. `963-1043`, llamada remota normal | Tras `waitexc` (`990`) escribe pila remota (`1015-1020`) y `x0…x7` (`1022-1023`). | Puede usar el primer o segundo puerto (`931-944`); `statereply` en `1034`. | Registrar cuál hilo/puerto entregó la excepción y las escrituras de argumentos antes de firmar. Un `return 0` no restaura la pila ni libera con seguridad el hilo pendiente. |
| 3. `1080-1104`, aparcado tras fallo en la entrada | En la rama iOS 16 no modifica el estado antes de firmar; la otra rama asigna la trampa cruda a PC/LR (`1092-1095`). | `exc2` es la segunda excepción; responde en `1096` y marca sesión no saludable solo después (`1100-1104`). | Conservar `exc2`, el marcador y la razón del fallo. Requiere una trampa firmada o una respuesta de recuperación comprobada antes de enviar; dejar el mensaje pendiente sin dueño tampoco es una salida segura. |
| 4. `1135-1152`, restauración tras trampa inesperada en iOS 16 | Copia `_originalState` y sustituye sus flags por los de `exc2` (`1136-1137`). | `statereply(&exc2, &restoreState)` en `1148`; `_originalThreadNeedsRestore` solo se limpia si se envía (`1151`). | Retener la obligación de restaurar, mensaje, puerto, estado original y flags observados. Confirmar identidad y restauración antes de limpiar el recibo; no responder con PC/LR crudos. |
| 5. `1194-1303`, restauración del hilo principal de SpringBoard | Instala handler y cambia `_trojanThreadAddr` (`1194-1201`), guarda el estado inicial (`1249`), ejecuta el bloque y copia flags de la nueva excepción al estado guardado (`1279`). Pide firmar `getpid` como PC (`1280-1283`), por lo que no es simplemente reenviar el PC original. | La segunda excepción llega en `1271`; responde en `1284`. El handler solo se puede quitar tras esa respuesta (`1285-1301`). | Recibo exclusivo del hilo principal con estado inicial, nueva excepción, handler, dirección anterior de `_trojanThreadAddr` y derecho de respuesta. Si falla PAC, conservar el handler no basta: hace falta una respuesta firmada y una comprobación de reanudación/restauración antes de liberarlo. |
| 6. `1315-1329`, restauración durante cierre | Cambia `state->__flags` por los de la excepción recibida (`1323`) antes de firmar. | `waitexc` en `1318`; responde en `1325`; limpia `_originalThreadNeedsRestore` solo tras éxito (`1328`). | Conservar estado anterior, mensaje y deber de restauración. Un fallo no debe perder el recibo ni autorizar el cierre de puertos; requiere recuperación comprobada del hilo. |
| 7. `2034-2086`, primer aparcado general | Guarda `_originalState` (`2034`), limpia `EXC_GUARD` en otros hilos (`2036-2038`) y fija `_originalThreadNeedsRestore` (`2061`) antes de firmar el `parkState` (`2075-2076`). | La primera excepción sigue en `exc`; responde en `2077`. Un fallo de envío llama `destroyRemoteCall` (`2078`). | El recibo debe incluir también las mutaciones de guard y la reserva del hilo original. No se puede considerar aborto limpio solo porque la firma no tocó `parkState`; el trabajo nativo previo ya cambió estado. |
| 8. `4362-4435`, primer aparcado iOS 16 | Guarda `_originalState` (`4362`), limpia AST y `EXC_GUARD` (`4405-4407`), fija `_originalThreadNeedsRestore` (`4428`) y luego firma el `parkState` (`4430-4431`). | La primera excepción sigue en `exc`; responde en `4432`. Un fallo llama `destroyRemoteCall` (`4433`). | Además del recibo de 7, conservar CPU/hilo y valores originales de las acciones iOS 16. No iniciar otro candidato ni liberar handler/puertos si la limpieza queda incierta. |

## Recibo mínimo antes de conectar el candidato de estado

Cada llamada necesita una identidad de intento y generación de sesión, el
hilo objetivo con una referencia de vida comprobable, el puerto receptor, el
`excmsg` completo **antes** de cambiar registros, la propiedad del derecho de
respuesta, el estado original y el candidato firmado, además de un registro de
escrituras previas de pila, guard o AST. La transición debe distinguir:

1. Excepción recibida y respuesta pendiente.
2. PC/LR firmados de forma válida **o** rechazo/resultado incierto del helper PAC.
3. Respuesta Mach enviada, fallo de envío, o respuesta aún pendiente.
4. Hilo reanudado y estado/restauración observados, o sesión en cuarentena con
   recursos retenidos.

`statereply == true` prueba el envío local, no que el hilo ejecutó o que la
restauración fue visible. Una excepción causada deliberadamente puede repetirse
si se responde sin cambiar PC; por ello **responder el estado original no es
un fallback general**. Tampoco basta omitir `statereply`: puede dejar el hilo
de SpringBoard esperando indefinidamente. Antes de integrar un rechazo PAC en
producción, cada sitio necesita una alternativa firmada/restaurada cuya
respuesta y efecto se puedan verificar, o una política de cuarentena que no
abandone un hilo activo sin dueño. El recibo de recursos del helper PAC en
`experiment/eagle-pac-state-transaction` cubre hilo/puerto/pila de ese helper,
pero no estos ocho mensajes de excepción.

## Comprobación local y puerta de promoción

`python3 scripts/characterize_pac_threadsetstate_failures.py` terminó con
código 0: dos fallos inyectados de LiveContainer dejan la excepción pendiente,
otros catorce traspasos modelados envían PC/LR crudos, y los ocho llamadores
siguen sin observar el resultado `void` de `signState`. Es una reproducción
de código, **no** una simulación de la vida de un hilo Mach. El modo
`--production-gate` permanece bloqueado intencionalmente mientras reproduzca
el defecto.

La siguiente implementación revisable debe ejecutar el cuerpo real de cada
llamador con fallos PC y LR por separado, comprobar el recibo antes de cualquier
respuesta o limpieza, y cubrir el retorno de `statereply`, pérdida de mensaje,
identidad cambiada, timeout y cierre repetido. Después hacen falta observación
en proceso descartable y en cada build objetivo de SpringBoard: hilo vivo,
respuesta, reanudación y Restore. Hasta entonces la ruta comunitaria y las
puertas de compatibilidad permanecen intactas. No se generó IPA.
