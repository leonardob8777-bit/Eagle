# Restauración de las imágenes de Passcode

La pantalla **Passcode** muestra **Restaurar imágenes guardadas** junto a Apply, incluso cuando no hay un tema seleccionado. El usuario confirma la operación antes de escribir. La restauración no cambia el valor del código de desbloqueo: únicamente intenta reponer las imágenes de los números.

Eagle guarda una copia de cada imagen antes de modificarla por primera vez. Al restaurar, lee las copias completas, escribe cada destino y verifica el resultado mediante lectura. Conserva las copias para poder reintentar si una escritura o su recuperación falla. La interfaz muestra un error y mantiene los detalles visibles cuando no puede verificar la restauración.

Antes de cambiar el primer número, Eagle comprueba que todas las copias que
corresponden al diseño actual y todos sus destinos se pueden leer. Así evita
una restauración parcial causada por una copia ya dañada o un destino ya
ilegible. Repite la lectura y la verificación durante cada escritura; si un
archivo cambia después de la comprobación previa o falla una escritura, la
operación aún puede quedar parcialmente restaurada y presenta un error para
que el usuario pueda reintentar con las copias conservadas.

## Alcance y límites

- La copia de Passcode contiene la imagen que Eagle pudo guardar antes de modificar ese número. Puede ser una imagen de Styles o de otra aplicación si ya había un tema activo. **Restaurar imágenes guardadas no garantiza el aspecto de fábrica.** La confirmación en la app advierte expresamente que un tema previo de Styles puede reaparecer.
- Una copia ausente, incompleta, no regular, simbólica o mayor de 8 MiB no autoriza la escritura. Si una copia propia corresponde a un destino que ya no existe en el layout actual, Eagle detiene la restauración antes de cambiar otros números.
- Las copias antiguas no contienen una versión de iOS ni un recibo de todos los destinos modificados. Una actualización de iOS puede cambiar el layout; en ese caso es posible que una restauración deba revisarse en el dispositivo. Las copias heredadas de Lara siguen siendo legibles donde correspondan, pero no permiten detectar todos los destinos históricos ausentes.
- La compilación y los verificadores comprueban el código, no la apariencia real del teclado de bloqueo. Para validar un dispositivo hay que aplicar un tema, comprobar el teclado, restaurar desde Passcode y comprobarlo de nuevo. Registrar modelo, versión exacta de iOS y resultado de cada paso.

## Verificación de código

`python3 scripts/verify_passcode_restore_entry.py` cubre la entrada visible, confirmación, estado y traducciones. `python3 scripts/verify_passcode_recovery.py` cubre copias, destinos ausentes, fallos de escritura y lectura segura. El conjunto de verificadores de Passcode también cubre preparación, rutas de copia y escritura con lectura posterior.
