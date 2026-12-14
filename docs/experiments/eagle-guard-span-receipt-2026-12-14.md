# EXC_GUARD: evidencia del bloque completo durante Restore

Rama aislada `experiment/eagle-guard-span-receipt`, basada en la integración
`9f2ff706`. Reutiliza los headers y fixtures de
`experiment/eagle-guard-receipt-candidate`; el adaptador DarkSword permanece
en `scripts/fixtures` para que el inventario nativo de producción no cuente
sus llamadas. `thread.m` y `RemoteCall.m` no incluyen el recibo y la ruta de
la comunidad sigue usando el comportamiento anterior.

El recibo previo verificaba los 32 bytes de cada escritura al aplicar y al
restaurar, pero no guardaba esos bytes entre las dos fases. Si el valor del
campo ya parecía original, `eg_restore` lo daba por restaurado sin mirar los
bytes vecinos. También podía restaurar un campo aplicado cuando un vecino
había cambiado después de Apply, y comparar solo contra el bloque ya cambiado.

Cada campo conserva ahora el bloque anterior y el posterior a su escritura.
Restore comprueba el bloque posterior antes de escribir y exige el bloque
original después. Si el campo ya vale el original, comprueba igualmente todo
el bloque anterior antes de descargarlo. Una discrepancia retiene el recibo
como incierto y no intenta la escritura del campo cambiado. Si la lectura
posterior de Apply falló, aún se permite una restauración de mejor esfuerzo,
pero el resultado incierto permanece persistente.

El fixture añadió dos casos: valor del campo aparentemente restaurado con
vecino alterado, y vecino alterado mientras el campo todavía tiene el valor
aplicado. Ambos deben quedar inciertos; en el segundo no se reescribe el campo.
Un tercer caso confirma que un campo ya restaurado con su bloque intacto
continúa por la ruta limpia. Los 18 casos del recibo y el adaptador DarkSword pasaron en macOS, bajo
sanitizadores y con comprobación de sintaxis `arm64e`.

Una revisión independiente detectó que la admisión de direcciones protegía
solo el ancho lógico del campo (4 u 8 bytes), mientras el escritor real toca
un bloque de 32 bytes. Ahora rechaza cualquier dirección cuyo bloque entero
desborde `uint64_t`; el fixture comprueba la frontera admisible y el rechazo
de los cinco campos al acercarlos al límite.

El layout moderno de Eagle ubica `os_reason` en `code−8` y
`exception_type` en `code−4`. Un segundo fixture usa memoria contigua byte a
byte con esa geometría. Los bloques de 32 bytes de esas tres escrituras se
solapan; una aplicación y Restore completos deben recuperar todos los bytes
originales. El fixture también simula un transporte que devuelve fallo tras
cambiar solo parte del bloque, con y sin cambio del campo lógico, y un éxito
que corrompe un byte vecino. En cada caso conserva el recibo incierto.
Ambos fixtures pasan con AddressSanitizer, UndefinedBehaviorSanitizer y
sintaxis `arm64e`.

El constructor de laboratorio `eg_build_plan` recibe offsets de un layout ya
seleccionado para la build exacta. En el layout moderno exige
`reason=code−8` y `type=code−4`; en el legacy exige ambos offsets a cero.
Suma bases y offsets sin desbordamiento, verifica que cada escritura de 32
bytes cabe, que los campos lógicos no se pisan y que el hilo conserva `tro` y
`ctid`. Con CPU, confirma dos veces que `active_thread` sigue siendo ese hilo.
Ante un offset, identidad o lectura inválidos, deja el plan vacío sin mutar
memoria. `eg_capture` también rechaza la geometría incorrecta aunque un
llamador intente crear `EGPlan` manualmente. El fixture byte a byte cubre
construcción moderna y legacy, CPU divergente, identidad que cambia, offsets
mal formados o desbordados y rechazo antes de cualquier escritura.

La revisión del código activo encontró un caso que este constructor detendría:
en `offsets.m`, la rama A10 para iOS 18.4+ cambia `code` a `0x358`, pero deja
`reason` y `type` con los valores derivados de `0x328`. Esos tres offsets no
cumplen la geometría moderna. No se cambió la tabla activa en esta rama; el
layout A10 debe verificarse por build antes de intentar integrarlo.

Esto fortalece la evidencia local, pero no vuelve atómico el escritor de 32
bytes. No hay dueño de recibos en la sesión real, ni propagación a las cuatro
inyecciones y siete limpiezas de `RemoteCall`, ni confirmación de vida del hilo
o CPU en un iPhone. El candidato no habilita iOS 26 ni demuestra Restore físico.
