# Poda acotada de temporales de Eagle Composer

Composer guarda una copia privada de la foto o el video elegido antes de
analizarlo. El lease elimina la copia cuando termina la importación normal,
pero un cierre abrupto puede dejarla en `tmp`.

Los nuevos nombres son `EagleMatch-<session UUID>-<item UUID>.img` o `.mov`.
Antes de cada importación de Composer se examinan hasta **256 entradas** del
directorio temporal y se eliminan hasta **ocho** archivos regulares directos
de sesiones anteriores. La sesión actual permanece aunque haya dos análisis
simultáneos. La fuente elegida se conserva tanto por ruta como por identidad
de archivo, incluso si PhotosPicker entrega una ruta con aspecto de borrador.
No se atraviesan subdirectorios ni enlaces; se excluyen archivos con enlaces
duros. El directorio se abre sin seguir un enlace final y la poda usa
`fdopendir`, `fstatat` y `unlinkat` sobre ese descriptor.

Los antiguos `EagleMatch-<UUID>.mov` quedan intactos porque su nombre no
demuestra a qué sesión pertenecen. Si hay más de 256 entradas ajenas delante
de los borradores, algunos pueden persistir incluso tras varias importaciones;
la poda no promete recuperar todos los restos. La comprobación de tipo
antes de `unlinkat` no elimina por completo la carrera ante una sustitución
concurrente; el directorio es privado y los nombres incorporan UUID aleatorios.
La ruta del directorio se valida otra vez antes de copiar, aunque una mutación
posterior del pathname todavía requeriría un copiador relativo a descriptor
para cerrarla por completo.

`verify_eagle_composer_draft_pruning.py` ejecuta el pruner y las rutas reales
de importación de foto y video en un directorio descartable. Cubre restos de
sesiones anteriores, lease activo, fuente con nombre antiguo, nombres legacy,
archivos ajenos, subdirectorios, symlinks, hardlinks, un directorio raíz
symlink y límites de escaneo y borrado con más de 340 entradas ajenas.
`verify_eagle_composer_photo_import.py` y
`verify_eagle_composer_movie_import.py` siguen pasando y el segundo comprueba
los tipos iOS con advertencias como errores. Estas pruebas no abren
PhotosPicker ni miden el almacenamiento después de cerrar Eagle en un iPhone.
