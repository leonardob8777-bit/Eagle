# Lectura del archivo elegido para Custom Overwrite

Fecha: 15 de diciembre de 2026. Corte `c07becf5` en la rama de integración.

La importación consultaba tipo y tamaño por pathname y luego abría el mismo
nombre con `FileHandle`. Una sustitución entre ambos pasos podía hacer que se
leyera otro archivo. La copia preparada se conserva hasta que termina la
escritura, pero el primer acceso seguía dependiendo de esa ruta mutable.

`readCompleteSource` ahora abre el componente final con `O_NOFOLLOW`,
`O_NONBLOCK` y `O_CLOEXEC`, comprueba por `fstat` que el descriptor sea regular
y mida entre 1 byte y 8 MiB, lee exactamente esa longitud y rechaza bytes
adicionales. Un segundo `fstat` comprueba dispositivo, inode, tamaño y tiempos
de modificación/cambio antes de aceptar la copia. El límite de 8 MiB se
aplica también si otro llamador pasa un `maximumSize` mayor.

Pasaron `verify_custom_overwrite_files.py` y
`verify_custom_overwrite_access.py`: importación, rechazo de symlink,
reemplazo de la selección mientras hay una escritura en curso, cierre,
lectura completa, readback y recuperación incierta. La prueba de archivos
añadió un caso que impide ampliar el límite de memoria del lector.

El descriptor fija el archivo final; no bloquea cambios simultáneos en su
contenido después del segundo `fstat` ni sustituye la verificación del destino
que hace el adaptador nativo. No se afirma aquí Apply o Restore físico.
