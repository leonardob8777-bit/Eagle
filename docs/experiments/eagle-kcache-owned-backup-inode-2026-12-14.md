# Identidad del respaldo aparcado por captura automática

Rama `experiment/eagle-kcache-owned-backup-inode`, derivada de `e9455a54` y
del arreglo de rechazo tardío `93ad6efc`. La captura automática ya guardaba
un `Bool` que indicaba si había aparcado el kernelcache anterior. Ese valor
evitaba borrar un respaldo creado cuando no existía archivo activo, pero no
identificaba el inode del archivo realmente aparcado. Si el pathname
`.eagle-previous` cambiaba mientras XPF resolvía offsets, la finalización
podía borrar el nuevo ocupante.

`parkExistingForCapture()` devuelve ahora `.noPrevious`,
`.parked(FileIdentity)` o `.uncertainParked`, con `nil` para rechazo antes de
aparcar. Toma `lstat` del nombre activo antes de aparcar y exige que el nombre
del respaldo después del `rename` conserve dispositivo e inode. Si el activo
cambia entre ambas lecturas y se aparca otro archivo, devuelve
`.uncertainParked`: el adaptador detiene la publicación y
`finishCapture()` exige recuperación, sin borrar ese respaldo. La importación
manual conserva `parkExistingAndReport()` y su flujo previo.

`finishCapture()` recibe el mismo recibo, conserva el respaldo durante la
validación de offsets y solo llama a `unlink` cuando el `lstat` del respaldo
coincide con el inode aparcado. Si el pathname fue sustituido, devuelve
`.validatedWithBackup` y deja el nuevo ocupante intacto. Una publicación
rechazada después de aparcar sigue dando `.recoveryRequired`, como en el
arreglo anterior. El adaptador DarkSword transporta el recibo a través de la
publicación y la finalización.

`verify_kernelcache_publication.py` ejecuta el helper Swift real e inyecta
una sustitución de `.eagle-previous` durante `validatePublished`: conserva
los bytes originales en el nombre al que se movieron y también el archivo
nuevo. Otras inyecciones sustituyen el activo justo después de su primera
lectura o crean uno después de un primer `ENOENT`: el helper aparca el inode
nuevo, marca la recuperación incierta y conserva los archivos. Comprueba
además que un respaldo propio que era un
enlace simbólico se borra sin seguir su destino. Pasan los verificadores de publicación,
importación manual, límite de captura, exclusión de operaciones, capacidad
del motor, componentes de Prepare y nombres nativos. La variante Release iOS
sin firma compiló para `arm64e`. No hubo IPA ni ejecución en un iPhone para
esta rama.

**Límite:** `lstat` seguido de `unlink` no es una operación atómica por
inode. Otro escritor aún podría sustituir el pathname entre esas dos llamadas;
por eso esto reduce una ventana comprobable, pero no constituye la
transacción completa de backup, vnode, XPF y restauración. Tampoco restaura
automáticamente un respaldo varado.
