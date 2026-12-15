# Card: serialización entre la vista individual y Styles

## Carrera identificada

`CardView` y `CompleteStyleManager` pueden abrirse desde la navegación actual de
Eagle. Ambos cambian el arte de la misma tarjeta de Wallet. La vista individual
aplicaba o restauraba una imagen de forma síncrona; Styles puede suspender su
operación durante una descarga o instalación de fondo después de preparar su
punto de recuperación. `isWorking` solo protege Styles frente a otra operación
del mismo administrador. Durante esa suspensión, Card podía cambiar el arte.
Entonces el punto Undo de Styles o una reversión podían usar una imagen ya
obsoleta. Es una carrera deducida del código; no se ha observado en un iPhone.

## Corrección

`EagleWalletCardOperationGate` reserva un token en el actor principal antes de
que Card o Styles lean, respalden o escriban el arte. Styles mantiene la reserva
durante sus suspensiones y la libera al terminar. Apply, Undo, Guardian y
Restore Original reservan Card solo si esa operación puede tocarlo. El intento
competidor muestra un mensaje para esperar y reintentar. Un token anterior no
puede liberar la reserva de otro. Si Card está ocupado mientras Styles también
necesita Passcode, Styles libera de inmediato la reserva de Passcode. Los cambios
del número de tarjeta y los flujos que no incluyen Card siguen independientes.

No se cambian los respaldos existentes, las verificaciones de lectura tras
escritura ni las reglas de restauración.

## Verificación y alcance

`python3 scripts/verify_wallet_card_crossflow_gate.py` compila la compuerta
real con comprobación estricta de concurrencia. Simula intentos cruzados durante
una suspensión, una liberación antigua, un error y una cancelación. El script
comprueba además que ambas rutas reserven antes de escribir y que Styles libere
las reservas en los cinco flujos. La prueba existente de Passcode se adaptó a
las reservas combinadas. Todo esto valida código ejecutado en macOS y el orden
de las llamadas; no demuestra la escritura efectiva de Wallet ni su efecto
visual en iOS. La compuerta funciona dentro del proceso Eagle y no coordina
otras aplicaciones. La compilación completa y una prueba física se harán en la
integración.
