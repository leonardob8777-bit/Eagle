# Restauración de Card con copias visibles sólo por VFS

La primera copia de una tarjeta ya reconocía respaldos que `FileManager` no
podía ver pero el VFS preparado sí podía consultar. La restauración desde Card,
la galería y la terminación de `pass.json` seguían preguntando únicamente a
`FileManager`; por eso podían ocultar Restaurar o informar que no había copia
cuando esa misma copia era visible por VFS.

`EagleWalletCardBackupService.backupExists(path:)` reúne la comprobación de
presencia local y VFS. Las cuatro entradas de restauración la usan. La lectura
completa y el marcador de copia inválida siguen a cargo de
`readVerifiedBackup`; detectar una ruta no autoriza una escritura si la copia
está incompleta o no se puede leer. La regla de primera copia al aplicar no
cambia.

La primera copia guarda el diseño y la información que tenía esa tarjeta
cuando Eagle hizo su primer cambio. Puede contener un tema o una terminación
modificada antes por otra herramienta; no certifica el estado de fábrica. Los
botones de Card y de su galería ahora dicen **Restaurar diseño guardado** o
**Restaurar terminación guardada**, y los resultados hablan de la copia
verificada. La operación y el respaldo son los mismos; solo se aclara qué
estado puede recuperar Eagle.

El fixture de `verify_wallet_card_backup_service.py` simula una copia visible
sólo por VFS y una ausente, y comprueba que Card ofrece la ruta correcta sin
sobrescribir la copia. También pasaron los verificadores de acceso a archivos
y galería. Falta comprobar Apply, Restore y el resultado visible en un iPhone
con una copia protegida real; estas pruebas locales no lo acreditan.
