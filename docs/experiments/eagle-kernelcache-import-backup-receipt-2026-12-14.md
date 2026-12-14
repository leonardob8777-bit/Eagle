# Recibo del backup en la importación manual de kernelcache

La importación manual publicaba un archivo validado, pero conservaba solo un
`Bool` para indicar si había apartado el kernelcache anterior. Si otra operación
sustituía `.eagle-previous` durante `validatePublished`, el rollback con
`RENAME_SWAP` podía instalar el sustituto como activo y devolver `.rejected`
como si hubiera restaurado el anterior. En la ruta de éxito, `discardBackup`
borraba el sustituto por nombre.

Una ejecución de las funciones reales, compiladas con el helper anterior a
este cambio, reprodujo ambos fallos:

- Con validación fallida: resultado `.rejected`, el sustituto quedó activo y
  su nombre de backup fue eliminado.
- Con validación exitosa: resultado `.applied`, se eliminó el sustituto que
  ocupaba el nombre de backup.

`ImportParkingReceipt` conserva el `dev`/`ino` del archivo que la importación
apartó. El rollback comprueba ese inode antes del intercambio y comprueba los
dos nombres después; si no puede demostrar la restauración, devuelve
`.recoveryFailed`. La ruta exitosa solo descarta el backup si todavía coincide
con el recibo. Si el backup fue sustituido, conserva tanto el importado activo
como el nuevo ocupante, devuelve `.recoveryFailed` y la interfaz limpia los
offsets guardados. Si el backup original sigue presente pero no se puede
eliminar, devuelve `.appliedWithBackup`.

Se conserva la conducta existente de importar cuando el nombre activo está
ausente y ya hay un backup anterior: la nueva importación no reclama ni borra
ese backup y devuelve `.appliedWithBackup` tras validar el activo. Un archivo
activo que cambia entre las dos observaciones produce `.uncertainParked`; el
fixture cubre tanto A→B como ausente→B. Si el activo observado desaparece
antes del segundo `lstat`, `.uncertainUnparked` impide publicar una sustitución:
la importación devuelve `.recoveryFailed`, la captura automática informa
recuperación necesaria y ninguna ejecuta XPF. También se retiró el helper
`discardBackup`, que borraba por nombre y ya no tenía llamadores de producto.

`python3 scripts/verify_kernelcache_import.py` compila el helper Swift real y
prueba esas sustituciones. La ejecución comparativa del helper anterior y el
nuevo mostró: fallo de validación `.rejected`→`.recoveryFailed` y validación
exitosa `.applied`→`.recoveryFailed`; el backup sustituido se conserva en ambos
casos nuevos.

El recibo es de proceso, no durable. Ni `lstat`→`RENAME_SWAP` ni
`lstat`→`unlink` forman operaciones atómicas de comparar y mutar: un escritor
con acceso al contenedor todavía puede cambiar el nombre entre ambos pasos.
La comprobación posterior al intercambio evita informar una restauración no
demostrada, pero no deshace por sí sola un intercambio incierto. El cambio no
demuestra restauración del vnode ni compatibilidad física en una versión de
iOS.
