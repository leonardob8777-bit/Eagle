# Continuación de la puerta nativa PAC y EXC_GUARD

Fecha: 15 de diciembre de 2026. Base: `b5bf05ce`, rama aislada
`experiment/eagle-native-restore-next-20261215`. Esta revisión no modifica
`EagleSources`, Prepare, Restore ni la matriz de versiones.

## Reproducción en la base actual

`python3 scripts/characterize_pac_threadsetstate_failures.py --production-gate`
terminó con código **2**: dos fallos de LiveContainer dejan la excepción
pendiente; otros catorce traspasos envían PC/LR crudos, y ocho llamadores de
`signState` no observan su resultado porque el método devuelve `void`. El
fixture también reprodujo que `threadsetstate` deja el bit temporal de
`TH_IN_MACH_EXCEPTION` tras un fallo y borra un bit que ya estaba establecido
tras éxito.

`python3 scripts/lab_guard_cleanup_observation.py --require-clean` terminó
con código **1**. En modo normal y con ASan/UBSan, la escritura omitida o la
lectura cero de AST de hilo/CPU dejó cuatro restauraciones sin observar. El
modo no estricto de ambos scripts documenta estos defectos; no constituye
una aprobación de producción.

## Contrato que todavía falta

`RemoteCall.m` tiene ocho respuestas que piden firma a `signState` después
de recibir una excepción Mach. La función reemplaza una firma PAC fallida
por una dirección cruda y no devuelve error. Algunos llamadores ya cambiaron
argumentos en la pila remota, acciones de excepción o guard antes de firmar.
Responder el estado anterior puede volver a provocar la misma excepción;
omitir la respuesta puede dejar SpringBoard esperando. Un cambio local del
retorno de `signState` o `threadsetstate` no proporciona por sí solo una
continuación firmada ni conserva el derecho de respuesta.

`clearguardexc` y `rc_ios16_clear_guard_ast_from_cpu` devuelven `void`. Siete
rutas consumen esas limpiezas y no reciben un resultado de lectura posterior
que distinga Restore de estado incierto. `destroyRemoteCall` retiene puertos
si la sesión queda en cuarentena, pero reemplaza `_threadList` por una lista
vacía incluso entonces. El coordinador Swift retiene un objeto tras teardown
fallido; esa retención no recupera las identidades de hilo ya descartadas.

## Decisión y siguiente prueba necesaria

**No promover un parche nativo parcial.** Un recibo por excepción debe nacer
al recibir `excmsg`, antes de mutar registros, pila, handler o guard. Debe
retener la identidad y vida del hilo/CPU, el mensaje y derecho de respuesta,
estado previo, escrituras efectuadas y generación de sesión. Cada uno de los
ocho sitios debe registrar firma, envío, reanudación y Restore, o dejar una
cuarentena con recursos y recibo conservados. Las siete limpiezas deben
propagar un resultado observado antes de que los llamadores continúen o
cierren. La puerta siguiente necesita cuerpos exactos con fallos PC/LR,
lectura/escritura, `statereply`, cambio de identidad y cierre repetido; después
se requiere observación del hilo real en un dispositivo admitido.

Esta base no cumple todavía el criterio de «solo queda prueba física» ni
justifica abrir efectos en iOS 26. No se generó IPA.
