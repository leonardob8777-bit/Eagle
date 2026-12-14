# EXC_GUARD: lectura final del recibo experimental

Rama aislada `experiment/eagle-exc-guard-receipt-review-2026-12-14`, creada
desde la integración `c6965a31`. Reutiliza, mediante cherry-pick, los cinco
commits del laboratorio de recibos que terminaban en `84a460ee`. Este corte
no conecta el candidato a `thread.m` ni `RemoteCall.m`; no cambia Prepare,
admisión de dispositivos, Apply ni Restore de la app instalada.

## Fallo reproducido y corrección local

El candidato anterior leía cada campo y su bloque de escritura de 32 bytes
inmediatamente después de restaurarlo. Tras procesar el último campo,
comprobaba la identidad del hilo/CPU y declaraba `EG_RESTORE_VERIFIED` sin
volver a leer los campos ya restaurados. Un cambio tardío de `code` o de
`cpu.pending_ast`, provocado durante esa comprobación final de identidad,
producía un falso `EG_RESTORE_VERIFIED`. El nuevo fixture falló con el código
anterior en la aserción `eg_restore(...) == EG_UNCERTAIN` (salida 134).

`eg_restore` ahora lee de nuevo todos los bloques tocados antes de descargar
el recibo. Para los bloques solapados del layout moderno, reconstruye cada
byte original a partir de la **primera** captura que lo cubrió; una captura
posterior puede contener ya un campo modificado por Apply. Comprueba la
identidad antes de cada lectura final y una vez más al terminar. Si un bloque
no coincide o falla una lectura, conserva `EG_UNCERTAIN_RETAINED`.

El fixture inyecta el cambio tardío en `code` y en `cpu.pending_ast` después
de la última escritura de Restore. Ambos quedan inciertos. Las rutas limpias
de layouts antiguos y modernos, incluidos bloques solapados, siguen
restaurando todos los bytes originales en memoria simulada.

## Propiedad del recibo durante Capture

Una revisión posterior encontró que `eg_capture` borraba el recibo al entrar,
incluso si guardaba `EG_UNCERTAIN_RETAINED` de un intento anterior. Ahora
rechaza con `EG_INVALID_PHASE`, sin leer ni escribir el transporte, cualquier
recaptura mientras el estado sea `EG_CAPTURED`, `EG_APPLIED` o
`EG_UNCERTAIN_RETAINED`. Los parámetros inválidos tampoco pueden borrar ese
estado. Un rechazo limpio conserva `EG_EMPTY` o `EG_RESTORED`; tras
`EG_RESTORE_VERIFIED`, el mismo almacenamiento sí puede capturar un intento
nuevo. El llamador debe crear cada `EGReceipt` inicializado a `{0}` antes del
primer uso; leer el estado de almacenamiento C sin inicializar sería
comportamiento indefinido. Los fixtures usan esa inicialización y cubren
rechazo activo/incierto, parámetros inválidos y reutilización verificada.

## Verificación y límite

- `python3 scripts/verify_guard_receipt_candidate.py`: pasó en macOS y con
  AddressSanitizer/UndefinedBehaviorSanitizer; también pasó sintaxis iOS
  `arm64e`. Probó 128 layouts seleccionados por `offsets_init()`, 115
  asignaciones y los cuatro rechazos limpios A10 de iOS 18.4/18.5.
- `python3 scripts/verify_guard_darksword_adapter.py`: pasó el adaptador
  experimental con sanitizadores y sintaxis `arm64e`.
- `python3 scripts/characterize_guard_exception_failures.py`: sigue mostrando
  el comportamiento inseguro del motor activo bajo fallos de transporte.
  Su PASS caracteriza el problema; no aprueba el candidato.

La lectura final reduce falsos positivos del recibo experimental, pero no
vuelve atómica la escritura DarkSword de 32 bytes ni impide que el kernel
cambie el hilo o la CPU inmediatamente después de la última lectura. Para
conectarlo al motor faltan el dueño persistente del recibo durante toda la
sesión, el adaptador de identidad/offsets validado por build y la propagación
de fallo limpio, aplicado e incierto en las cuatro inyecciones, siete
limpiezas y los caminos `pending_ast` de iOS 16. Un estado incierto debe
retener handlers/puertos y bloquear reintentos; la ruta actual aún no cumple
ese contrato. La tabla A10 iOS 18.4/18.5 conserva además un layout moderno
incoherente, que el candidato rechaza. No hay prueba física de excepción ni
restauración y no se generó IPA.
