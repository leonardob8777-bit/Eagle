# Recuperación de la biblioteca Custom Media

La biblioteca de Island y Dock guarda sus selecciones en `Library.json` y los
bytes importados bajo `Assets` y `Thumbnails`. Si el índice, una foto o una
miniatura deja de poder leerse, Eagle muestra un aviso y «Reintentar», desactiva
Importar y Aplicar, y conserva Restore. No restablece la biblioteca ni borra
archivos para ocultar el error. Tras reparar el índice o el archivo afectado,
Reintentar vuelve a cargar las selecciones existentes.

Un índice ausente con archivos todavía presentes también se considera
incierto. La primera importación de una biblioteca nueva publica antes un
índice vacío: si la escritura del medio falla o la app se interrumpe antes del
commit, la siguiente apertura conserva un catálogo válido y permite repetir
la importación. Los archivos de una importación interrumpida quedan fuera del
catálogo y solo entran en la limpieza acotada de huérfanos después de una
hora. No se atribuyen como medios ya aplicados.

El fixture `verify_eagle_custom_media_library_recovery.py` ejecuta el almacén
y fachada reales con índices dañados en el arranque y durante Importar,
Editar y Borrar. Comprueba que el índice, la foto y la miniatura se conservan,
que se publica el error y que la misma selección reaparece al reparar el
índice. También simula un fallo de escritura en la primera importación y su
reintento después de recuperar permisos. `verify_eagle_custom_media_store.py`
mantiene las pruebas anteriores de cuotas, enlaces y borrado selectivo.

## Límite de recuperación

En instalaciones anteriores a este cambio pudo interrumpirse la primera
importación después de mover bytes pero antes de crear `Library.json`. En ese
caso Eagle bloquea nuevas escrituras para preservar esos bytes; «Reintentar»
no puede reconstruir por sí solo superficie, edición y estado aplicado. Esos
archivos necesitan una recuperación manual conservadora o una función futura
de exportación. No se deben borrar automáticamente para volver a habilitar la
biblioteca. Tampoco se ha probado este flujo en un iPhone físico.
