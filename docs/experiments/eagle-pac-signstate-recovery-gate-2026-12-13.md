# Puerta de recuperación para `signState`

Auditoría de solo lectura en `experiment/eagle-pac-fail-closed`, basada en
`f48ee1d2`. Esta rama no cambia `RemoteCall.m`, `threadsetstate`, las puertas
de compatibilidad ni la política PAC que usa la comunidad.

## Riesgo observado

En `TaskRop/RemoteCall.m`, `signState` llama a `remotepac` para PC y LR. Si
recibe cero o `UINT64_MAX`, reemplaza el resultado por la dirección sin firma,
limpia los flags de firma del estado y devuelve `void`. Sus llamadores pueden
enviar ese estado mediante `statereply` y continuar aunque la firma haya
fallado. El verificador de fallos tempranos PAC cubre los consumidores
directos, pero no ejercita esta cadena.

El código público de [XNU `machine_thread_state_convert_from_user`](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/arm64/status.c)
ilustra que el kernel autentica PC/LR al recibir un estado arm64e. Esta fuente
no acredita el comportamiento de la build exacta de cada iPhone ni demuestra
que el fallback actual funcione o falle allí. Tampoco permite concluir que
retener un mensaje de excepción sea una recuperación segura.

## Ocho llamadores que deben revisarse juntos

| Línea aproximada de `RemoteCall.m` | Operación después de `signState` | Recibo o recuperación necesaria |
| --- | --- | --- |
| 845 | Inicia una llamada desde una excepción pendiente con `statereply` | Confirmar firma de PC y LR antes de responder; conservar identidad, mensaje y puerto de la excepción si falla. |
| 1008 | Inicia una llamada remota normal con `statereply` | Impedir respuesta y nuevas llamadas ante un resultado incierto; conservar la sesión para cierre verificado. |
| 1069 | Aparca el hilo tras fallo en la entrada de una llamada | No sustituir el trap por direcciones sin firma; definir una respuesta de excepción o restauración comprobable antes de liberar el puerto. |
| 1131 | Intenta restaurar el hilo original tras un trap inesperado en iOS 16 | Conservar `_originalThreadNeedsRestore` hasta confirmar la respuesta y la identidad del hilo. |
| 1264 | Restaura el hilo principal de SpringBoard tras una operación | Verificar la firma y la restauración antes de retirar el handler; un simple `return false` puede dejar el hilo principal bloqueado. |
| 1308 | Restaura el hilo original durante teardown | Devolver fallo sin borrar el recibo ni liberar los puertos o la reserva nativa. |
| 2048 | Aparca el primer hilo durante inicialización fuera de iOS 16 | Definir un aborto que no reenvíe punteros sin firma ni deje un hilo suspendido sin seguimiento. |
| 4403 | Aparca el primer hilo durante inicialización de iOS 16 | Aplicar el mismo aborto preservando también los recibos de acciones de excepción de iOS 16. |

Los ocho puntos usan mensajes de excepción o estados de hilo cuya vida debe
conservarse hasta un resultado comprobable. Cambiar solo la firma de
`signState` a `BOOL` y devolver antes de `statereply` puede bloquear el hilo
objetivo. Responder con el estado original tampoco es una salida general:
algunas excepciones fueron provocadas deliberadamente y podrían repetirse.
`statereply` exitoso acredita el envío Mach, no por sí solo la ejecución ni la
restauración observada del hilo.

## Orden de una implementación revisable

1. Hacer que el helper PAC informe por separado firma válida, fallo limpio y
   estado incierto. Comprobar la terminación de su hilo y no liberar pila o
   puerto hasta que esa vida esté resuelta. `threadsetstate` debe ofrecer el
   mismo tipo de resultado antes de usarlo dentro del helper.
2. Calcular PC y LR firmados en variables locales. Cambiar flags y estado
   solo cuando ambas firmas estén verificadas; conservar el estado de entrada
   intacto ante fallo. No enviar PC/LR crudos en una ruta PAC sin una prueba
   independiente de esa semántica en la build objetivo.
3. Definir por llamador un aborto/restauración con identidad del hilo,
   mensaje de excepción, puerto, estado original y confirmación posterior.
   Una recuperación incierta debe impedir reintentos, marcar la sesión no
   saludable y conservar la reserva y los derechos necesarios para analizarla.
4. Inyectar fallos al firmar PC y LR por separado en fixtures que ejecuten
   los bloques nativos de cada llamador. Comprobar ausencia de `statereply`
   con punteros sin firma, ausencia de reintentos y conservación de recibos.
   Repetir compilación iOS `arm64e` y pruebas de cierre.
5. En un dispositivo de laboratorio con modelo y build registrados, probar
   primero un proceso descartable y después SpringBoard: respuesta de
   excepción, estado y vida del hilo, ausencia de bloqueo/reinicio, efecto y
   restauración. Un build y mocks no prueban esos resultados.

**Decisión:** no integrar un cambio parcial en `signState` ni declarar cerrada
la transacción PAC. La rama queda como diseño y puerta de evidencia; no se
generó IPA ni se ejecutó un intento en dispositivo.
