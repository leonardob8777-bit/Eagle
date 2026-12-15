# Borrado de Custom Media y limpieza de almacenamiento

`EagleCustomMediaDiskStore.delete` publica primero el índice sin la selección y
después intenta retirar su foto o video y miniatura. Mantiene ese orden: borrar
los bytes antes del índice podría dejar una selección visible sin archivo si
la aplicación se interrumpe. El borrado físico solo afecta al inode regular
que Eagle observó antes del commit; un reemplazo en esa ruta se conserva.

El resultado ahora distingue **selección retirada** de **almacenamiento
liberado y comprobado**. Si el sistema deniega `unlink` después del commit, la
biblioteca se actualiza, la interfaz informa que no se confirmó la limpieza y
no afirma que el archivo desapareció. Al volver a abrir Eagle, la limpieza
acotada de huérfanos puede reintentar el archivo propio si ya pasó una hora y
se recuperaron los permisos.

`verify_eagle_custom_media_store.py` reproduce el caso con `Assets` sin permiso
de borrado: índice vacío, foto todavía presente, resultado parcial y retiro
posterior por la limpieza acotada. `verify_eagle_custom_media_library_recovery.py`
comprueba el mismo resultado en la fachada de la biblioteca.

Esta corrección comprueba el estado observable tras `unlink`; no convierte la
publicación atómica de `Library.json` en una transacción durable frente a un
apagado o pérdida de energía. Una garantía de ese tipo requiere un journal y
sincronización de índice, archivos y directorios antes de retirar bytes.
