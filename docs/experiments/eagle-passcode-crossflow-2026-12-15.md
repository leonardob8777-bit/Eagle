# Passcode: serialización entre la vista individual y Styles

## Carrera identificada

`PasscodeView` aplicaba y restauraba en una cola global. Su estado `processing`
era local a la vista y `isApplying` se publicaba tarde en Apply y nunca en
Restore. `CompleteStyleManager` protegía sus propios flujos con `isWorking`,
pero no consultaba ese estado de Passcode. Ambos pueden escribir los mismos PNG
de `TelephonyUI-*`. Si una operación comenzaba durante el `await` de una descarga
de Styles, la instantánea, escritura, verificación o reversión de la otra podía
intercalarse. Esta es una carrera deducida del código; no se observó en un
iPhone físico.

## Cambio aislado

`EaglePasscodeOperationGate` reserva un token único en el actor principal antes
de iniciar una cola global o un `Task` que puede tocar Passcode. El token se
conserva durante la instantánea, el `await`, las escrituras y las reversiones.
Solo su propietario puede liberarlo. Cada flujo libera el token en un `defer`;
la validación previa de Restore Original de Styles lo libera también si falla.
Un segundo intento recibe un mensaje visible para esperar y reintentar.

Los flujos de Styles que no incluyen Passcode obtienen una reserva vacía y
pueden continuar mientras otra operación cambia los dígitos. La compuerta
cubre Apply y Restore de la vista de Passcode; Apply de pack y composición,
Undo, Guardian y Restore Original de Styles cuando corresponda.

## Verificación y límites

`python3 scripts/verify_passcode_crossflow_gate.py` compila la compuerta real
con concurrencia estricta y comprueba intentos cruzados durante una suspensión,
liberación ante fallo o cancelación, rechazo de liberación por un token antiguo y progreso de
Card. El script verifica además que ambos flujos reserven antes del trabajo y
liberen en todos los ramales visibles. Pasaron también las pruebas de escritura,
recuperación, transacción y entrada de restauración de Passcode, las pruebas de
idioma y el análisis sintáctico Swift de los archivos editados.

La compuerta es local al proceso Eagle. No coordina otras aplicaciones ni
demuestra el efecto final de los PNG en iOS. Tampoco sustituye la verificación
de lectura tras cada escritura existente. La compilación completa y el ensayo
físico quedan pendientes de la integración.
