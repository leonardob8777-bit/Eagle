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

Esto fortalece la evidencia local, pero no vuelve atómico el escritor de 32
bytes. No hay dueño de recibos en la sesión real, ni propagación a las cuatro
inyecciones y siete limpiezas de `RemoteCall`, ni confirmación de vida del hilo
o CPU en un iPhone. El candidato no habilita iOS 26 ni demuestra Restore físico.
