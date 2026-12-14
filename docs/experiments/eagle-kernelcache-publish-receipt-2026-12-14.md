# Identidad publicada del kernelcache

Rama aislada `experiment/eagle-kcache-publish-identity-2026-12-14`, creada desde
`a258d892` de la integración. Esta corrección protege la publicación de un
archivo temporal de Eagle; no modifica el motor DarkSword ni la admisión de iOS.

`publishWithReceipt` validaba el descriptor del staging pero hacía
`renameatx_np` sobre su nombre. Si el archivo abierto se movía y otro IMG4
válido ocupaba ese nombre, la función podía devolver éxito y publicar el
sustituto. La importación manual podía descartar el backup después de una
validación que observó otro inode.

Ahora el publicador compara `device` e `inode` del nombre con el descriptor
antes de aparcar el cache anterior, de nuevo después de esa preparación y
tras el rename en el destino. Solo devuelve `published` si el destino coincide.
Un rename que termina con otra identidad devuelve `uncertain`; no borra el
ocupante ni reclama sus bytes. La captura automática comprueba el recibo otra
vez antes de descartar el backup. La importación manual devuelve
`recoveryFailed` si el cache anterior ya fue aparcado o si la identidad se
vuelve incierta, y conserva el backup para recuperación.

`verify_kernelcache_publication.py` sustituye el staging por otro IMG4 válido
antes y después de aparcar un cache previo. Comprueba que el sustituto no se
publica, que un reemplazo temprano conserva el cache activo y que un
reemplazo tardío conserva el backup. `verify_kernelcache_import.py` sustituye
el destino durante la validación y comprueba `recoveryFailed`, cache previo en
backup y ausencia de borrado del nuevo ocupante. Los casos normales y de fallo
existentes siguen pasando, al igual que los gates de captura, identidad,
capacidad y Prepare.

La comprobación y el rename por nombre no son una operación POSIX atómica de
identidad. Un escritor capaz de ocupar la ruta privada aleatoria entre la
última comprobación y el descarte del backup todavía podría provocar un estado
incierto. La captura nativa también sigue pendiente de retener ambos vnodes,
verificar la escritura de `v_data` y confirmar la restauración antes de
atribuirle una transacción completa. No se probaron Prepare ni el efecto en
un iPhone físico.
