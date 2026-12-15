# RemoteCall: vida del objeto en cuarentena

Revisión de fuentes del 15 de diciembre de 2026 sobre `b841bab1`. Es una
auditoría de propiedad en host; no ejecuta SpringBoard ni prueba el estado de
los hilos o puertos remotos.

`EagleNativeRemoteLease.c` guarda `identity` como `void *` y deja el nodo en
la lista cuando `eagle_rc_lease_finish_session(identity, false)` envenena el
lease. Ese nodo **no retiene** un objeto Objective-C. En `RemoteCall.m`, el
teardown incierto conserva `threadList` dentro del objeto y marca `_destroyed`.
La conservación de esa evidencia depende por tanto de que otro dueño mantenga
el objeto vivo hasta salir del proceso.

La revisión de los callsites actuales encontró esos dueños:

- Los coordinadores Swift `EagleRemoteCall{Setup,FreshSession,Teardown,Daemon}Coordinator`
  entregan el objeto fallido a `EagleRemoteCallSessionStore.quarantinedSessions`,
  una matriz fuerte que vive durante el proceso. La ruta explícita
  `EagleAccessManager.retainFailedDetachedRemoteCall` usa el mismo almacén.
- Los constructores nativos que devuelven `nil` llaman
  `cleanupFailedInitialization`; si `destroyRemoteCall` falla, el objeto se
  conserva en el array estático `quarantinedSessions` de `RemoteCall.m`.
- `persistence.m`, `ota.m` y `screentime.m` poseen arrays estáticos propios
  cuando sus llamadas directas a `destroyRemoteCall` fallan.

Así, **no se encontró en estos callsites actuales una liberación demostrada
del objeto de una sesión enferma**. La seguridad de vida útil sigue distribuida:
el lease nativo no puede hacer fuerte un puntero Swift/Objective-C, y un caller
nuevo que destruya y descarte la última referencia dejaría el nodo crudo y
perdería `threadList`. La revisión tampoco cierra los problemas PAC y
EXC_GUARD documentados en el contrato de recibos: conservar el objeto no
verifica que un hilo esté parado, que su excepción se haya respondido ni que
el estado remoto se haya restaurado.

Para una futura centralización, la propiedad fuerte y el registro nativo de
lease deben tener una sola frontera que cubra **todos** los callers antes de
cambiar producción. No se introduce en esta revisión un retain parcial que
altere la vida de sesiones funcionales.
