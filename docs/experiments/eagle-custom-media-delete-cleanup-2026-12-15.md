# Borrado de Custom Media y limpieza de almacenamiento

`EagleCustomMediaDiskStore.delete` publica primero el índice sin la selección y
después intenta retirar su foto o video y miniatura. Mantiene ese orden: borrar
los bytes antes del índice podría dejar una selección visible sin archivo si
la aplicación se interrumpe. Eagle comprueba el inode antes de `unlink` y
conserva un reemplazo que ya sea visible en esa comprobación.

El resultado ahora distingue **selección retirada** de **ambos `unlink`
confirmados**. Si el sistema deniega `unlink` después del commit, la
biblioteca se actualiza, la interfaz informa que no se confirmó la limpieza y
no afirma que el archivo desapareció. Al volver a abrir Eagle, la limpieza
acotada de huérfanos puede reintentar el archivo propio si ya pasó una hora y
se recuperaron los permisos.

Un reemplazo o traslado del inode original antes de `unlink` también da un
resultado parcial, aunque la ruta inicial ya no contenga el original. Existe
una carrera residual entre `lstat(path)` y `unlink(path)` si otro proceso con
acceso al contenedor privado sustituye la ruta en ese instante: el bloqueo de
Eagle solo serializa sus propias operaciones dentro del proceso. El resultado
positivo verifica los `unlink` observados y los nombres posteriores; no
demuestra espacio físico liberado en APFS ni excluye esa carrera externa.

`verify_eagle_custom_media_store.py` reproduce el caso con `Assets` sin permiso
de borrado: índice vacío, foto todavía presente, resultado parcial y retiro
posterior por la limpieza acotada. `verify_eagle_custom_media_library_recovery.py`
comprueba el mismo resultado en la fachada de la biblioteca.

Esta corrección comprueba el estado observable tras `unlink`; no convierte la
publicación atómica de `Library.json` en una transacción durable frente a un
apagado o pérdida de energía. Una garantía de ese tipo requiere un journal y
sincronización de índice, archivos y directorios antes de retirar bytes.
