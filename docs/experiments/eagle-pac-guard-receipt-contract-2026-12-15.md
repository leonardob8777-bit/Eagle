# Contrato propuesto para recibos PAC y EXC_GUARD

Fecha: 15 de diciembre de 2026. Sitios auditados desde `27470073`; el corte
posterior `423f9c57` conserva `_threadList` en cuarentena sin alterar estos
sitios. Rama aislada: `experiment/eagle-pac-receipt-next-20261215`.
**Diseño y auditoría de fuente,
sin cambio del motor ni aprobación de compatibilidad.**

## Estado comprobado en la fuente

- `RemoteCall.m` ofrece ocho traspasos `signState` → `statereply`. `signState`
  devuelve `void`; si falla `remotepac` para PC o LR sustituye la firma por la
  dirección sin firmar. Solo la ruta LiveContainer comprueba ese resultado,
  pero retorna sin responder la excepción pendiente. Las otras rutas pueden
  enviar la dirección cruda. El fixture estricto existente
  `characterize_pac_threadsetstate_failures.py --production-gate` sigue rojo.
- `thread.m` tiene `injectguardexc` con escrituras sin readback y
  `clearguardexc` con retorno `void`. Seis de sus siete llamadores también
  llaman al limpiador de AST de CPU de iOS 16, que devuelve `void`. Una lectura
  cero y una escritura perdida no se distinguen de una limpieza real. El
  fixture estricto `lab_guard_cleanup_observation.py --require-clean` sigue
  rojo.
- `threadsetstate` ya conserva el valor previo de `TH_IN_MACH_EXCEPTION` tras
  fallo o éxito y comprueba la escritura, desde `aef11bd3`. La puerta estricta
  sigue roja por los traspasos `signState` y las excepciones pendientes.
- `exc.m` recibe `excmsg` con `MACH_RCV_MSG`; `statereply` usa el puerto de
  respuesta de ese mensaje con `MACH_MSG_TYPE_MOVE_SEND_ONCE`. `excmsg` no
  contiene por sí mismo una identidad de hilo inequívoca.
- El teardown actual conserva puertos, hilos de ayuda, `_threadList` y el
  lease en una sesión en cuarentena. Eso evita una liberación prematura, pero
  todavía no constituye un recibo completo ni prueba una restauración.

El inventario reproducible es
`python3 scripts/audit_native_exception_receipt_sites.py [--json]`. Ancla
el orden, el método y la respuesta cercana de cada sitio. **Solo comprueba
fuente; no prueba que una excepción real haya sido recuperada.**

## Ocho traspasos de estado firmados

En la tabla, `S` es el identificador del inventario y las líneas son las de
esta base. El recibo de la excepción debe existir **al recibir `excmsg`,
antes** de cualquiera de las mutaciones indicadas. También debe estar
vinculado al recibo de preparación del handler/guard, iniciado antes.

| ID | `RemoteCall.m` | Contexto y primera mutación tras recibir la excepción | Recurso que puede quedar pendiente |
| --- | ---: | --- | --- |
| S1 | 861 | `doRemoteCallWithPendingException`: escribe argumentos extra en pila remota y x0–x7 del estado local; firma PC/LR para arrancar la llamada. | Excepción recibida de la primera llegada; LiveContainer puede retornar sin responder. |
| S2 | 1024 | `doRemoteCallInternalTimeout`: escribe pila remota y x0–x7 antes de firmar. | Primera respuesta de llamada; fallo de firma se envía sin un resultado comprobable. |
| S3 | 1085 | Mismo método, fallo en la entrada de la llamada: firma la trampa de aparcamiento en la rama iOS 16 temporal. | Segunda excepción; la rama alternativa escribe LR/PC crudos. |
| S4 | 1147 | Mismo método, trampa de retorno inesperada: copia `_originalState`, reemplaza `__flags` por los de la excepción y firma el estado de restauración. | Segunda excepción; `_originalThreadNeedsRestore` no prueba identidad ni estado restaurado. |
| S5 | 1280 | `doRemoteCallSyncOnMainThread`: tras ejecutar el bloque, cambia `__flags` del estado principal guardado y firma la respuesta de restauración. | Handler del hilo principal y segunda excepción; no se debe retirar handler hasta respuesta verificada. |
| S6 | 1324 | `restoreTrojanThreadWithState`: reemplaza `state->__flags` por los de la excepción y firma el estado de restauración. | Excepción de teardown; `state` puede ser `_originalState`. |
| S7 | 2079 | `initRemoteCallForProcess`: después de inyectar/limpiar guard de candidatos, copia el estado de llegada y firma la primera trampa de aparcamiento. | Primera excepción y guard de varios hilos; LiveContainer desvía por S1. |
| S8 | 4436 | `initRemoteCallForProcessIOS16`: después de escoger hilo activo y limpiar guard de candidatos, firma la primera trampa. | Primera excepción, AST de hilo/CPU y posible cambio de hilo activo. |

Una respuesta cercana en la fuente no equivale a éxito. En S1–S2 ya pudo
haber una escritura remota de pila. En S7–S8 ya hubo mutaciones de guard antes
de recibir `excmsg`. Un simple retorno `BOOL` desde `signState` deja sin
resolver esos efectos y el derecho de respuesta.

## Siete limpiezas y el inicio real del recibo

| ID | `RemoteCall.m` | Ruta | Limpieza actual |
| --- | ---: | --- | --- |
| G0 | 2040 | Preparación no iOS 16, todos los hilos inyectados tras la primera excepción. | Solo `clearguardexc`. |
| G1 | 3195 | Sonda PACIA de primera llegada, sin gadget. | CPU y después hilo. |
| G2 | 3204 | Sonda PACIA antes de responder hacia el gadget. | CPU y después hilo. |
| G3 | 3230 | Sonda PACIA antes de responder el estado original. | CPU y después hilo. |
| G4 | 4345 | iOS 16, timeout de primera excepción. | CPU y después hilo, luego teardown. |
| G5 | 4401 | iOS 16, inventario de primera llegada. | CPU y después hilo, luego respuesta original y teardown. |
| G6 | 4412 | iOS 16, ruta normal antes de aparcar. | CPU y después hilo para todos los candidatos. |

Las **cuatro** inyecciones están en líneas 1979 (no iOS 16), 4105
(búsqueda de hilo activo), 4231 (candidato iOS 16) y 4301 (respaldo inactivo).
Se instala el puerto de excepción **antes de inyectar**. Por tanto, el recibo
de preparación debe crearse antes de intentar instalar el handler del primer
candidato; un recibo nacido solo al recibir `excmsg` pierde el estado previo
de handler y guard. Debe existir un subrecibo por hilo candidato, incluso si
la inyección falla a mitad o nunca llega una excepción.

## Datos mínimos y reglas de propiedad

1. **Sesión/objetivo:** identidad del objeto `RemoteCall`, generación del
   lease nativo (`EagleNativeRemoteLease`), tarea y proceso esperados, puertos
   primero/segundo, estado del handler previo y su dueño. Ningún recibo de una
   generación puede consumirse en otra.
2. **Hilo/CPU antes de instalar/injectar/limpiar:** dirección de hilo validada
   dentro de la tarea, `ctid` y `thread_ro`, pertenencia a `_threadList`,
   `cpuData` y `CPU_ACTIVE_THREAD` cuando proceda, layout de offsets por
   versión, `AST_GUARD`, código y tipo de guard previos, AST pendiente de CPU,
   opciones del hilo y acciones de excepción previas. Fallo o ambigüedad de
   lectura impide la primera escritura. Revalidar identidad y CPU justo antes
   de cada escritura y su readback; CPU activo puede cambiar.
3. **Excepción recibida:** copia íntegra de `excmsg` y estado ARM original,
   puerto de recepción, `msgh_id`, derecho `msgh_remote_port` send-once y
   fase de propiedad del derecho. Relacionar la excepción con un candidato
   vivo y único; el mensaje `EXCEPTION_STATE` no trae por sí solo un puerto
   de hilo. Si no se puede atribuir, no responder ni liberar por suposición.
4. **Mutaciones:** registrar en orden preimagen, dirección/tamaño, valor
   solicitado y readback de cada escritura de pila, registros, flags,
   handler, guard y opciones. Registrar por separado resultado de firma PC y
   LR, flags y diversificador usados, respuesta intentada/aceptada, nueva
   excepción observada y restauración. No tratar un `void`, una escritura
   intentada ni un `statereply == true` como prueba de efecto final.
5. **Restauración:** demostrar misma tarea/hilo/`ctid`/`thread_ro`/generación,
   preimagen conocida y readback de cada campo propio. Preservar bits de
   otros propietarios: no borrar un `AST_GUARD` o `TH_IN_MACH_EXCEPTION`
   preexistente; no escribir un word de AST de CPU que otro actor cambió. Una
   comparación seguida de escritura no es atómica: si hay carrera o no existe
   primitiva segura, mantener cuarentena.

El recibo debe pasar por estados monótonos como `captured → mutated →
signed → reply_submitted → continuation_observed → restored`. `uncertain`
es terminal para esta sesión: en particular, un fallo o resultado ambiguo
de `mach_msg` **no autoriza repetir** un envío con derecho send-once ni
liberar el puerto. Una firma fallida **no autoriza** una respuesta con PC/LR
crudos. Responder el estado original también puede repetir la misma
excepción; solo una continuación segura demostrada puede responderse.

En cuarentena conservar el objeto/lease, los puertos, `excmsg` y la fase del
derecho send-once, la lista e identidad de hilos, CPU observado, preimágenes,
log de escrituras, estados original/firmado y recursos de memoria compartida
que permitan inspección. Impedir nuevas operaciones y doble teardown. El
teardown actual ya retiene varios de estos recursos, pero pone `_trojanMem`
en cero y no mantiene un recibo por excepción; no se debe interpretar esa
retención como una recuperación completa.

## Puerta host determinista que falta

El siguiente fixture debe extraer o invocar los **cuerpos nativos reales**
con lecturas/escrituras Mach y kernel simuladas. Debe anclar los ocho sitios
`S`, siete `G` y cuatro `I`, ejecutar las rutas con estado preexistente en
layout legacy y moderno, y devolver fallo si una ruta continúa, libera un
recurso o declara Restore sin observación. Casos mínimos:

| Caso inyectado | Resultado exigido antes de aceptar el cambio |
| --- | --- |
| Firma PC devuelve `0`; firma LR devuelve `UINT64_MAX`, por separado en S1–S8. | Ninguna respuesta con puntero crudo; derecho/estado quedan con dueño explícito y la sesión se detiene o usa una continuación validada. |
| Lectura previa de guard/CPU/opciones/handler falla o devuelve cero ambiguo. | Cero escrituras posteriores y cero declaración de Restore; recibo y lease en cuarentena si ya hubo preparación parcial. |
| Escritura de AST, código guard, pila, flags u opciones se pierde o se aplica parcialmente. | Readback detecta discrepancia; no se avanza a otra fase ni se atribuye limpieza. |
| `statereply` falla antes de enviar o su resultado/consumo de derecho es ambiguo. | No hay segundo envío ciego; puerto, mensaje, derecho y sesión retenidos según fase. |
| Respuesta se acepta pero no aparece la excepción/continuación esperada. | Timeout deja sesión incierta; no se libera handler ni se anuncia éxito. |
| Restauración falla en cada paso o `threadsetstate` falla con bit temporal preexistente/ausente. | Preimagen se conserva; no se borra bit ajeno ni se marca Restore por éxito de una sola llamada. |
| Cambian `ctid`, `thread_ro`, generación, tarea o `CPU_ACTIVE_THREAD` entre captura y escritura. | Ninguna escritura en el nuevo dueño ni readback atribuido al hilo viejo; cuarentena. |
| Dos hilos inyectados, uno falla, llega respuesta del otro; teardown se repite. | Recibos independientes; ningún reply o limpieza duplicada y ninguna liberación cruzada. |

Primero se esperan fallos de la implementación actual, como en los dos
fixtures de caracterización. El fixture de producción solo será verde con
resultados observados en los cuerpos reales y sus llamadores. Mantener ambos
gates estrictos existentes sin rebajar aserciones ni cambiar códigos de
salida. Después se requiere en dispositivo admitido lectura de identidad,
handler, AST/guard, estado de hilo y Restore alrededor de una operación real,
incluidos fallo y timeout. Un host fixture o una compilación no demuestran
compatibilidad con iOS 26 ni un efecto físico.
