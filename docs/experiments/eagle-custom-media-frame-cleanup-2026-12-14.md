# Limpieza selectiva de fotogramas temporales

Rama aislada `experiment/eagle-frame-package-cleanup-2026-12-14`, basada en
`50622537`. No cambia el render ni Apply/Restore de Island o Dock.

Antes, la poda de sesiones anteriores, la liberación de un paquete y el
`catch` de un render fallido llamaban a `FileManager.removeItem` sobre una ruta
de directorio. Una comprobación previa de `lstat` no impedía que la ruta
se sustituyera antes del borrado recursivo.

Ahora la poda abre el directorio temporal con `O_NOFOLLOW`, comprueba su
identidad y recorre como máximo 256 entradas por pasada. Cada candidato se
abre con `openat` y se examina desde ese descriptor. La limpieza solo acepta
archivos regulares directos llamados `frame01.png` a `frame17.png`, de hasta
2 MiB cada uno y sin enlaces duros. Examina como máximo 18 hijos para
rechazar un paquete con contenido adicional, verifica sus identidades y borra
los fotogramas con `unlinkat` relativos al directorio abierto. Después intenta
quitar únicamente el directorio vacío con `AT_REMOVEDIR`; nunca recorre
subdirectorios ni sigue enlaces. La poda elimina como máximo ocho paquetes
por pasada y conserva nombres de la sesión actual. Los nombres heredados
`EagleCustomFrames-<UUID>` no tienen un recibo de sesión inequívoco y quedan
intactos para la limpieza del sistema.

El paquete en uso guarda la identidad del directorio creado. Al liberar su
último dueño, o al fallar el render después de crearlo, la limpieza exige esa
misma identidad y las identidades de cada fotograma escrito. Si la ruta o
un fotograma se reemplazó, o si contiene contenido desconocido,
deja el paquete para inspección o limpieza posterior del sistema. Un fallo
antes de capturar la identidad también deja el directorio en vez de borrar
una ruta de propiedad incierta.

El fixture real verifica un paquete abandonado, liberación normal y paquete
activo, sustitución de un fotograma o por otro directorio o enlace, raíz enlazada, hijos
anidados, enlace simbólico, enlace duro, fotograma demasiado grande y más de
320 entradas de distracción. Mantiene las pruebas de render de Dock, Island,
GIF y video. Los verificadores de snapshot de foto, timeline de video y
pertenencia al proyecto también se ejecutan en esta rama.

Queda una ventana `fstatat` → `unlinkat` frente a una sustitución simultánea
del *mismo* nombre por otro escritor con acceso al directorio privado. POSIX
no ofrece aquí un borrado condicional por inode. La poda de un paquete de
sesión anterior tampoco conoce las identidades originales de sus fotogramas;
solo acepta la forma estricta descrita arriba. El cambio evita el borrado
recursivo de rutas sustituidas y limita el efecto de esa ventana a entradas
directas del paquete. Una carpeta muy poblada puede dejar paquetes antiguos
fuera de las primeras 256 entradas; el sistema puede limpiar `tmp` después.
No se ha medido la limpieza en un iPhone ni se ha verificado un efecto de
SpringBoard por este cambio.
