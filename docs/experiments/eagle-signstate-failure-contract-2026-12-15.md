# Firma PAC y respuesta a excepciones: contrato pendiente

Fecha: 15 de diciembre de 2026. Rama aislada:
`experiment/eagle-signstate-failure-20261215`.

## Hallazgo reproducido

`RemoteCall.signState` devuelve `void`. Si `remotepac` devuelve `0` o
`UINT64_MAX`, sustituye la firma fallida por PC o LR sin firmar y limpia las
banderas de firma. Siete de sus ocho lugares de llamada responden después a
la excepción con ese estado; la ruta de LiveContainer detiene la primera
respuesta, pero deja el hilo remoto esperando. El fixture extrae el método y
las expresiones de respuesta reales: reproduce 14 respuestas con PC/LR crudos
y dos excepciones LiveContainer pendientes.

| Lugar | Estado al fallar la firma |
| --- | --- |
| `doRemoteCallWithPendingException` | LiveContainer conserva la excepción sin responder. |
| `doRemoteCallInternalTimeout`, primera respuesta | Puede enviar PC/LR crudos al hilo original o auxiliar. |
| `doRemoteCallInternalTimeout`, entrada fallida | iOS 16 puede enviar un trap de parqueo crudo. |
| `doRemoteCallInternalTimeout`, restauración tras trap inesperado | Puede enviar la restauración con PC/LR crudos. |
| Restauración del hilo principal | Puede responder al hilo principal de SpringBoard con PC/LR crudos. |
| `restoreTrojanThreadWithState` | Puede responder al hilo original con PC/LR crudos. |
| Parqueo inicial no iOS 16 | Puede enviar PC/LR crudos antes de verificar `getpid`. |
| Parqueo inicial iOS 16 | Puede enviar PC/LR crudos antes del probe. |

Las tres llamadas directas a `remotepac` que firman traps fuera de
`signState` ya comprueban `0` y `UINT64_MAX` antes de usar el valor.

## Por qué no basta con devolver `false`

`statereply` envía un derecho `send-once` de la excepción con `RetCode=0` y el
nuevo estado. Omitir esa respuesta deja el hilo remoto esperando. Responder
con el estado recibido tampoco constituye una restauración general: en una
llamada posterior puede contener precisamente el PC del trap de parqueo, y
su repetición vuelve a lanzar la excepción. En el hilo principal esto puede
bloquear SpringBoard. El origen de la excepción iOS 16 tampoco lleva un
recibo de identidad de hilo confirmado.

El [XNU público de Apple](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/exception.c)
continúa hacia otros handlers si una respuesta a `EXCEPTION_STATE` devuelve
error, pero ese código público no prueba la semántica de respuesta ni el
resultado visible de los builds físicos admitidos por Eagle. Enviar un error
podría acabar en una señal o un reinicio; no se incorpora sin observar el
derecho `send-once`, la identidad del hilo y el resultado en el dispositivo.

## Corrección acotada de `threadsetstate`

`threadsetstate` también formaba parte de la puerta de fallos PAC. Antes,
si `thread_set_state` fallaba, dejaba `TH_IN_MACH_EXCEPTION` puesto. Si ese bit
ya estaba puesto, una llamada exitosa lo borraba. Ahora añade el bit solo
cuando falta, verifica la escritura y restaura el valor anterior tanto en
éxito como en fallo. Si las opciones cambian durante la operación o no puede
comprobar la restauración, devuelve fallo y conserva el estado incierto para
que el caller lo trate como tal. No cambia los argumentos ni la respuesta de
`thread_set_state`.

`characterize_pac_threadsetstate_failures.py --production-gate` prueba en el
cuerpo real el fallo de `thread_set_state`, bit previo, éxito, fallo de la
escritura temporal, fallo de la restauración y mutación concurrente. La parte
`threadsetstate` pasa; la puerta total sigue roja por las ocho rutas
`signState`. Se requieren un contrato de propiedad de excepción por sesión y
una prueba física de respuesta y Restore antes de declarar resuelto el motor.
