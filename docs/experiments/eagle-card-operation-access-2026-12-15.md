# Card: acceso válido durante cambios y escaneos

Fecha: 15 de diciembre de 2026. Rama aislada
`experiment/eagle-card-operation-access-20261215`, basada en `c6795f00`.

## Hallazgo

La Galería Card podía conservar visible «Restaurar diseño original» después de
perder `sbxready`. La ruta `CardView.restoreimg` leía el respaldo y podía intentar
una escritura sin repetir la comprobación de Prepare. La edición y restauración
de `pass.json` tenían la misma omisión. Un escaneo de Wallet iniciado antes de
perder Prepare podía publicar una lista antigua al terminar.

## Corrección

Cada cambio de imagen, tema, terminación o restauración comprueba al empezar
que Prepare sigue listo y que el ID, ruta y archivo de la tarjeta elegida
coinciden con el inventario vigente. Los cambios de `pass.json` comparten la
reserva Card existente con Styles. Al perder Prepare se invalidan el escaneo,
el selector de imagen y las tarjetas antiguas; un resultado tardío no puede
repoblarlas. En la galería, el botón Restore muestra Prepare junto al botón
cuando falta acceso y conserva la selección para volver a intentarlo.

No se cambió la secuencia de respaldo, escritura, lectura posterior, rollback
ni limpieza de caché. Las vistas previas y la selección de temas siguen
disponibles sin Prepare.

## Evidencia y límite

Pasaron `verify_wallet_card_safety.py` (incluye pérdida de acceso y escaneo
tardío), `verify_wallet_card_crossflow_gate.py`,
`verify_wallet_card_backup_service.py`, `verify_wallet_theme_gallery.py`,
`verify_eagle_localization.py`, `verify_eagle_vietnamese.py` y el parseo Swift
de los tres archivos modificados. La galería tuvo typecheck aislado para iOS
16. Falta una compilación completa de `CardView` y la prueba de Apply/Restore
en un dispositivo. Este cambio aislado no generó IPA.
