# Recuperación nativa: trabajo local antes de la prueba física

Rama aislada `experiment/eagle-pac-state-transaction`, base `5e37bbdd`.
No cambia la ruta de Prepare/RemoteCall que usa la comunidad. El candidato
`EaglePACStateCandidate.h` implementa solo la fase de **construir un estado de
hilo en memoria**: calcula PC y LR firmados en variables locales y copia flags,
PC y LR a la salida únicamente después de verificar ambas firmas. No sustituye
`signState`, no responde una excepción ni controla el hilo auxiliar PAC. Un
retorno inválido del firmador deja entrada y salida sin cambios.

`verify_pac_state_candidate.py` compila el helper real y ejecuta fallos en PC
y LR por separado, salida inválida, campos omitidos y éxito completo. Pasó.
También pasó la comprobación de sintaxis con clang para `arm64e-apple-ios16.0`.
Estas pruebas no ejercitan `remotepac` ni una excepción Mach real.

El segundo componente aislado, `EaglePACHelperReceipt.h`, posee los tres
recursos del helper PAC: hilo, puerto de excepción y pila. La adquisición
registra incluso recursos devueltos junto a un error; un éxito sin handle se
marca como recurso no rastreable. La limpieza libera la pila **solo** después
de que el backend informe terminación comprobada del hilo, retiene todos los
recursos si el resultado es incierto y permite reintentar la destrucción del
puerto sin doble liberación. La clasificación distingue `signed`,
`rejectedCleanly` y `uncertainRetained`; un resultado PAC válido no se anuncia
como éxito si permanece un recurso sin cerrar.

Los fixtures C `verify_pac_helper_acquisition.py` y
`verify_pac_helper_receipt.py` ejecutan las funciones reales del recibo con
operaciones nativas inyectadas. Cubren fallo de creación del hilo, asignación
de pila y puerto, handle perdido, petición de terminación sin confirmación,
fallo de terminación, fallo y reintento al destruir el puerto, y liberación
única de la pila. Ambos pasaron; también compiló el header para `arm64e`.
Las operaciones Mach concretas todavía no están conectadas.

El tercer componente de laboratorio aborda `threadsetstate`. En la ruta
actual, `thread_get_options` y `thread_set_options` no comunican fallos. El
código activa `TH_IN_MACH_EXCEPTION`, retorna sin limpiar si falla
`thread_set_state`, y en el éxito borra el bit incluso si ya estaba activado
antes de la llamada. El nuevo `EagleThreadOptionsReceipt.h` conserva el valor
original y la identidad `t_tro`/`ctid`, distingue rechazo limpio, bit previo,
campo aplicado, campo restaurado e incertidumbre. Comprueba identidad y valor
antes y después de cada intento; tras una escritura fallida o lectura
posterior fallida no reintenta a ciegas. Una falla simulada de
`thread_set_state` entre inicio y fin conserva el deber de restaurar.

`darksword.h/m` tienen ahora lectura comprobada de 16 bits y escritura
comparada con lectura posterior del campo, aún sin consumidores de producción.
`verify_darksword_checked_write16.py` ejecuta esas funciones reales con un
transporte de 32 bytes simulado y fallos antes/después de mutar. El fixture
`verify_thread_options_receipt.py` ejecuta el recibo real con bit previo,
cambio de identidad, fallo de lectura/escritura y restauración. Ambos pasaron.
Un recibo `FIELD_RESTORED` demuestra únicamente el valor observado del campo:
el transporte reescribe 32 bytes y no bloquea otros escritores del kernel.
Tampoco hay todavía una referencia de vida del objeto thread, un adaptador
Mach o un almacén de cuarentena. Por ello `threadsetstate` sigue usando la
ruta comunitaria, sin promocionar este recibo a producción.

La fuente pública de [XNU `thread.c`](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/thread.c)
ubica la disposición final de hilos en una cola de terminación. En el código
actual, `paccleanup()` llama `thread_terminate()` sin comprobar el retorno y
destruye puerto/libera pila enseguida. Por precaución, el futuro adaptador no
debe traducir solamente `KERN_SUCCESS` a `STOP_VERIFIED` tras un timeout: aún
necesita demostrar que el hilo ya no puede ejecutar sobre esa pila en la build
objetivo. Sin esa prueba, el recibo retiene recursos y pone la sesión en
cuarentena. También falta un almacén persistente de recibos inciertos; no se
puede perder uno al salir de `remotepac`.

## Piezas que se pueden implementar y comprobar por separado

| Orden | Entregable de código | Puerta local antes de conectarlo |
| --- | --- | --- |
| 1 | Resultado de tres estados y recibo de vida para `remotepac`: firma válida, fallo limpio antes de crear hilo, o resultado incierto después de crearlo. El dueño de recursos está implementado en laboratorio; faltan el adaptador Mach, la prueba de terminación y el almacén de cuarentena. | Los fixtures de adquisición y liberación pasaron con operaciones inyectadas. Falta ejecutar el cuerpo nativo de `remotepac` con fallos de `thread_set_state`, `thread_resume` y espera de excepción; ninguna liberación mientras el hilo pueda seguir vivo. |
| 2 | `threadsetstate` debe guardar las opciones originales, usar lectura y escritura verificables del campo de 16 bits y restaurar exactamente el valor anterior en éxito y fallo. La lectura/escritura y el recibo del campo están implementados en laboratorio; faltan vida del hilo, adaptador y cuarentena. | Pasaron los fixtures de bit previo presente/ausente, fallo simulado de `thread_set_state`, fallo de escritura y lectura posterior, identidad cambiada y ausencia de reintento incierto. Falta ejecutar el adaptador real y cubrir la escritura de 32 bytes bajo las condiciones del kernel objetivo. |
| 3 | Conectar el candidato PAC a `signState` con resultado explícito. No modificar el estado de entrada ni reenviar PC/LR sin firma cuando falla. | Ejecutar el método real con firmador simulado: fallos individuales de PC/LR dejan el estado intacto y no hay `statereply` con un candidato inválido. |
| 4 | Recibo de excepción para los ocho llamadores de `signState`, con identidad de hilo, estado original, puerto, mensaje pendiente, resultado de respuesta y política de recuperación por cada ruta. | Fallos inyectados en cada llamador; retención de derechos y sesión en cuarentena si el hilo no se puede reanudar o restaurar. Cubrir el hilo principal de SpringBoard y los caminos iOS 16 por separado. |
| 5 | Recibo de `EXC_GUARD` por hilo: `tro`/`ctid`, offset y valor original de AST, código, razón/tipo. Escribir los campos comprobados antes de activar AST; restaurar por comparación y lectura posterior. | Ejecutar las funciones nativas reales con ceros válidos, lectura corta, fallo antes/después de mutar, cambio de identidad y limpieza repetida. Las cuatro inyecciones y siete limpiezas de `RemoteCall.m` deben propagar el resultado incierto. |
| 6 | Extender el mismo recibo a `pending_ast` y CPU observada en iOS 16. Detener la búsqueda de candidatos tras un handler instalado o una mutación incierta. | Fixture de cambio de hilo activo entre captura y limpieza, fallo de propagación y fallo de restauración de CPU; ninguna segunda inyección si persiste el recibo. |
| 7 | Recibo de captura de kernelcache: reservar backend, retener **ambos** vnodes, comprobar `v_data`, escribir con comparación y restaurar antes de publicar. Incluir copia, staging, XPF y backup en una sola transacción. | Fixture de fallo de pin, lectura, escritura, copia, fsync, rename y XPF; resultado distinto para rechazo limpio y estado kernel incierto. No descartar backup antes de XPF ni publicar si la restauración no está confirmada. |

Un `Bool` de escritura comparada no basta para decidir que no hubo mutación:
el transporte actual reescribe un bloque de 32 bytes. Los recibos deben
conservar lo necesario para diagnosticar el caso incierto y bloquear nuevos
intentos dentro de la sesión. Solo después de completar cada consumidor y sus
fixtures se puede considerar integrar la nueva ruta en una rama de laboratorio
con puerta de modelo/build exactos. La ruta comunitaria debe permanecer como
opción separada durante esa comparación.

## Dependencia específica del dispositivo y la build

La fase de vnode no puede terminarse correctamente con el árbol actual:
`vnodebyopen()` cierra el descriptor antes de devolver el puntero y el fallback
`vn_childvnode()` devuelve un puntero del namecache sin referencia. No existe
un backend `vnode_get`/`vnode_ref`/`vnode_put` aquí. Incrementar `v_iocount`
por escritura directa no demuestra el contrato de bloqueo del kernel. Hace
falta identificar y verificar la adquisición y liberación de **origen y
destino** en cada build admitida, incluyendo el fallback cuando el kernelcache
no se puede abrir. Sin esa semántica, la dirección puede reciclarse antes de
restaurar; la copia y la publicación no deben usarla.

PAC y `EXC_GUARD` también requieren observar en un proceso descartable y luego
en SpringBoard la excepción real, la vida del hilo, las lecturas posteriores y
la restauración en cada familia de iOS. La compilación `arm64e`, los mocks y
un simulador no prueban esos efectos. Las puertas de Apply de iOS 26 son otro
problema: dependen del host/renderizador de SpringBoard y no se abren al
sustituir el motor Prepare.

**Estado:** las fases en memoria del candidato PAC, dueño de recursos y recibo
del campo de opciones están implementadas en laboratorio. `remotepac`,
`threadsetstate` y sus llamadores aún no usan esos componentes.
PAC/EXC_GUARD/vnode no están listos para decir que solo falta prueba física.
No se generó IPA ni se modificó el motor activo.
