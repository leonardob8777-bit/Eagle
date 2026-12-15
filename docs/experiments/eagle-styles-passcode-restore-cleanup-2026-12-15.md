# Styles Passcode Restore: comprobación de limpieza

## Problema y cambio

Styles conservaba `OriginalPasscode.plist` después de restaurar los dígitos si fallaba la validación final o el borrado del archivo. `clear()` ocultaba esos errores y `restoreOriginals()` comunicaba éxito. Un intento posterior podía encontrar un respaldo antiguo y aplicar de nuevo sus imágenes.

La limpieza ahora valida el estado de Undo, abre el directorio de recuperación sin seguir un enlace en su último componente, comprueba que el registro es un archivo regular con un solo enlace y lo retira mediante `unlinkat` sobre el mismo descriptor. Confirma la ausencia de la entrada y la identidad del directorio antes de comunicar éxito. La ausencia previa es idempotente. Un registro con enlace físico se conserva y se declara fallo: no se presupone que sea seguro retirar una copia histórica compartida.

La lectura o validación que falla **antes** de restaurar los dígitos mantiene el comportamiento previo: se detiene antes de usar otro respaldo. Tras la escritura y lectura de vuelta, Styles publica el recibo `released` antes de retirar el respaldo. Si esa publicación falla, el respaldo sigue disponible. Si falla la limpieza, el respaldo puede permanecer o haber sido retirado; el recibo permite distinguir esos estados en un reintento. La interfaz comunica «Restore incomplete», conserva Undo y permite repetir Restore antes de aplicar otro estilo. Después intenta Card y los fondos. Los mensajes se tradujeron a español, chino, ruso y vietnamita.

## Validación local

- `scripts/verify_style_recovery_reads.py`: 53 casos con archivos temporales y métodos extraídos de producción. Cubre éxito, ausencia, validación fallida, `unlinkat` fallido, sustitución de entrada, enlace físico, `fsync` fallido y reintento. El caso de flujo de Styles comprueba resultado parcial, continuación de Card/fondos y preservación de Undo; luego completa el reintento y distingue «ya restaurado» de un respaldo ausente.
- `scripts/verify_style_recovery_storage.py` y `scripts/verify_passcode_originals.py`: verifican migración y persistencia con archivos temporales.
- La compilación completa de la app y la prueba física de **Styles Passcode Restore** son pasos separados. El reporte previo del usuario sobre Aura Studio/Restore en iPhone 16 Pro con iOS 18.6.2 no demuestra este flujo específico. Tampoco se ha comprobado este cambio en iOS 26.

El descriptor reduce la exposición a sustitución del directorio y el resultado se marca parcial si se observa una entrada nueva. POSIX no ofrece en este flujo una operación atómica «comprobar inode y retirar solo ese inode»; una sustitución adversaria entre la última comprobación y `unlinkat` sigue siendo una carrera residual. El gate de operaciones Passcode serializa los cambios propios de Eagle y el registro reside en el directorio privado de la app.
