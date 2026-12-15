# Passcode directo: publicación de copias nuevas

Estado: **candidato aislado, no integrado en la rama estable**. La ruta actual
comprueba `hasBackup` y luego usa `Data.write(.atomic)` para una copia nueva.
Si otro actor crea el destino entre esas operaciones, la escritura puede
reemplazar la copia aparecida. No se ha reproducido esa carrera en un iPhone.

La lectura y restauración de copias Eagle/Lara existentes siguen usando sus
rutas anteriores. Para publicar una **copia nueva**, `backupIfNeeded` comprueba
que Application Support, `EaglePasscode` y `Originals` sean directorios reales;
abre `Originals` con `O_NOFOLLOW` y verifica que el descriptor siga señalando
el directorio nombrado. Si un componente es un enlace simbólico, se detiene
antes de crear el recibo o escribir el dígito.

Los bytes nuevos se escriben y sincronizan en un archivo temporal abierto con
`openat` y `O_EXCL`. `renameatx_np(..., RENAME_EXCL)` publica la copia en una
sola operación solo si el nombre final aún no existe; luego se relee la copia
mediante el recibo. El SDK iPhoneOS 26.5 declara esta API desde iOS 10. El
primer candidato usaba `linkat` y después `unlinkat`: se descartó porque una
interrupción entre ambos podía dejar dos enlaces y hacer que la lectura segura
rechazara una copia válida.
Así, una copia que aparezca entre la comprobación inicial y la publicación no
se reemplaza. Si una verificación falla tras publicar la copia, Eagle informa
fallo y conserva la copia; no declara Apply exitoso. La protección no vuelve
transaccionales la copia, el recibo y `UserDefaults` ante pérdida de energía.
Una interrupción antes del rename puede dejar un temporal
`.eagle-original-<UUID>.tmp` de hasta 8 MiB. El candidato no los recoge; para
liberarlo haría falta una limpieza selectiva que compruebe tipo, enlace,
antigüedad y directorio mediante descriptores, sin borrar respaldos válidos.

El fixture `verify_passcode_write_safety.py` ejecuta el gestor real con rutas
temporales. Comprueba la ruta normal, restauración y fallos de escritura,
recibos perdidos/corruptos, legado Lara/Eagle, `Originals` redirigido y un
destino competidor que no debe reemplazarse. `verify_passcode_recovery.py`
comprueba los diez dígitos y la restauración. Esta revisión no ejecutó Apply
en un iPhone; en particular, `renameatx_np` dentro del contenedor de la app requiere
prueba física antes de considerar esta ruta validada para usuarios.

La compilación Release sin firma para iPhone terminó `BUILD SUCCEEDED`, sin
errores ni advertencias, con ejecutable arm64e. Registro:
`/private/tmp/eagle-passcode-publication-1215-final-build.log`;
UUID del ejecutable `83E2D94E-C577-37B0-B620-FDED7948C480`. La prueba de
dependencias confirmó XPF integrado y ausencia de `libgrabkernel2`. Los
fixtures corrieron como procesos macOS con archivos temporales; no se ejecutó
el método dentro de una app de Simulator ni en un iPhone físico. Eagle no tiene
un target XCTest que permita hacerlo sin añadir un gancho de prueba al producto.
