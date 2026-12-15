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
recibo de forma atómica y sincroniza su archivo y directorio. El recibo
permanece tras la operación. Al leer una copia con recibo, Eagle exige bytes
completos y coincidencia exacta con tamaño y SHA256, incluso cuando la marca
de `UserDefaults` quedó pendiente o se perdió. Un recibo corrupto bloquea la
lectura. Una marca antigua sin recibo sigue bloqueando la copia. Las copias
anteriores sin marca ni recibo conservan la lectura previa.

Si el archivo `.backup` desaparece pero queda el recibo, Eagle solo vuelve a
crearlo desde bytes que coinciden con el original registrado. Esto evita
guardar un tema ya aplicado como si fuese el original de fábrica.

## Pruebas y límites

`python3 scripts/verify_wallet_card_backup_service.py` pasó con estos casos:
respaldo completo y marca pendiente; respaldo parcial con marca y sin ella;
alteración de igual tamaño; recibo corrupto; marca antigua sin recibo; y
respaldo perdido con origen cambiado. `git diff --check` pasó. El compilador
Swift del fixture compiló el servicio real con concurrencia estricta.

Estas pruebas usan archivos temporales de macOS y un VFS simulado. No prueban
una escritura real de Wallet ni el resultado visible en un iPhone. La
sincronización previa reduce la ventana de pérdida del recibo ante la caída del
proceso, pero no constituye una prueba de persistencia ante un corte físico de
energía o un fallo de APFS. `UserDefaults` sigue sin ser una transacción
atómica con Wallet; por ello el recibo del archivo, y no esa preferencia,
autoriza las copias nuevas.
