# Wallet Card: recibo previo para la copia original

## Fallo reproducido

`EagleWalletCardBackupService` marcaba una copia como pendiente en `UserDefaults`,
escribía y verificaba los bytes originales, y después quitaba la marca. Si la
marca quedaba persistida tras una interrupción, un archivo `.backup` completo
seguía bloqueado: `readVerifiedBackup` no permitía restaurarlo y
`saveIfMissing` no permitía aplicar otro tema. El fixture reproduce ese estado
con el servicio real y una copia original intacta.

## Candidato aislado

Antes de escribir `.backup`, Eagle guarda en Application Support un recibo
pequeño que incluye ruta, tamaño y SHA256 de los bytes originales. Escribe el
recibo de forma atómica y comprueba sus bytes antes de escribir `.backup`. El
recibo y su marca protectora permanecen tras la operación. Al leer una copia
con recibo, Eagle exige bytes completos y coincidencia exacta con tamaño y
SHA256, incluso si se pierde la preferencia. Si desaparece el recibo, la marca
impide que una copia nueva se acepte como copia antigua. Un recibo corrupto
bloquea la lectura. Una marca antigua sin recibo sigue bloqueando la copia.
Las copias anteriores sin marca ni recibo conservan la lectura previa.

Si el archivo `.backup` desaparece pero queda el recibo, Eagle solo vuelve a
crearlo desde bytes que coinciden con el original registrado. Esto evita
guardar un tema ya aplicado como si fuese el original de fábrica.

## Pruebas y límites

`python3 scripts/verify_wallet_card_backup_service.py` pasó con estos casos:
respaldo completo y marca persistente; respaldo parcial con marca y sin ella;
alteración de igual tamaño; recibo perdido o corrupto; marca antigua sin recibo;
y respaldo perdido con origen cambiado. `git diff --check` pasó. El compilador
Swift del fixture compiló el servicio real con concurrencia estricta.

Estas pruebas usan archivos temporales de macOS y un VFS simulado. No prueban
una escritura real de Wallet ni el resultado visible en un iPhone. La
publicación atómica ordena el recibo antes del backup para una caída del
proceso, pero no garantiza persistencia ante un corte físico de energía o un
fallo de APFS. Se evitó exigir `fsync` del directorio desde el actor principal
para no bloquear Card o rechazar dispositivos que no admitan esa operación.
`UserDefaults` sigue sin ser una transacción atómica con Wallet: si se pierden
*a la vez* el recibo y la preferencia protectora, no se puede distinguir una
copia nueva de una copia antigua sin limitar la compatibilidad existente.

## Directorio padre del recibo

Una prueba posterior creó un enlace simbólico en el padre inmediato del
directorio de recibos. Antes del cambio, `createDirectory` y la escritura
atómica seguían ese enlace: el servicio aceptaba la copia y publicaba el
recibo fuera de su ruta prevista. El fixture reprodujo el fallo antes de la
corrección. Ahora la lectura ignora el directorio redirigido y no toma de él
ningún recibo. Una copia heredada sin marca sigue legible; una copia nueva con
marca se bloquea por falta de recibo fiable. La escritura comprueba el padre
antes y después de crear el directorio de recibos, incluyendo su identidad de
dispositivo e inode. La prueba exige que no se publique un recibo ni una copia
por esa ruta. Un padre ausente también permite leer copias heredadas sin
marca, y se crea antes de guardar una copia nueva.

Esta comprobación no inmoviliza el directorio durante toda la operación: un
proceso con permiso para cambiar Application Support todavía podría sustituir
la ruta entre `lstat` y `Data.write(.atomic)`. La garantía completa requeriría
publicar el archivo con operaciones relativas a descriptores de directorio y
validar la cadena de padres. No se probó un contenedor de iPhone en esta ronda.
Si se pierde la marca protectora de una copia nueva y además el padre queda
redirigido, esa copia sería indistinguible de una heredada sin recibo; este
límite conserva la compatibilidad de restauración de las copias antiguas.

## Marca protectora malformada

La lectura anterior convertía un valor presente pero malformado de
`eagle.wallet.invalidBackups` en una lista vacía. Si además faltaba el recibo,
podía aceptar una copia parcial nueva como si fuese un backup heredado. Ahora
solo un valor ausente representa la lista histórica vacía; un valor presente
de tipo incorrecto bloquea la lectura sin sobrescribirlo. Una copia con recibo
íntegro sigue disponible porque su tamaño y SHA256 se comprueban directamente.

Al crear una copia nueva, Eagle comprueba la marca antes de publicar el recibo,
añade la ruta, relee la preferencia y detiene la operación antes del write del
backup si la marca es inválida o su actualización no aparece. El fixture del
servicio real cubre recibo perdido con marca malformada, bloqueo de copia nueva,
conservación del valor inválido, escritura de preferencia descartada y reintento
después de recuperar la escritura. Esto reduce una vía de pérdida de original;
no convierte `UserDefaults` en almacenamiento durable ante pérdida física de
energía ni resuelve la pérdida simultánea del recibo y la marca.
