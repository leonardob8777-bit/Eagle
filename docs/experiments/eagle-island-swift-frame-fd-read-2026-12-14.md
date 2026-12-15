# Island: lectura acotada de fotogramas en Swift

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/island-swift-fd-read-2026-12-14`, derivada de `ac049e0a`.

`EagleIslandGalleryPackage.validFrames` consultaba el tamaño de cada PNG por
ruta y luego lo abría con `Data(contentsOf:)`. Entre ambas acciones se podía
sustituir un archivo pequeño por uno grande o por un enlace. La validación
nativa al aplicar ya fijaba su descriptor, pero la preparación y el uso de la
caché en Swift aún tenían esa ventana.

Ahora la preparación abre una vez el directorio con `O_DIRECTORY|O_NOFOLLOW`
y cada nombre fijo `frame01.png` a `frame17.png` con `openat|O_NOFOLLOW`.
`fstat` exige archivo regular de un solo enlace y entre 1 byte y 2 MiB.
La lectura usa un buffer de 64 KiB y no reserva por encima del tamaño
comprobado; comprueba fin de archivo y tamaño tras leer. El hash, el preflight
PNG y `UIImage` reciben esos mismos bytes. Si falla cualquier comprobación,
la caché se considera inválida y se conserva el flujo anterior de descarga,
publicación y reversión.

`verify_island_swift_frame_fd_read.py` falló antes del cambio porque no había
lector por descriptor. Con el lector real compilado en Swift 6 estricto, la
prueba conserva el directorio original pese a sustituir su ruta y rechaza
archivo sobredimensionado, symlink, hardlink y FIFO. El verificador histórico
fija por hash sólo el nuevo lector y `validFrames` antes de proyectar la
implementación pública; sus escenarios de ZIP, caché y recuperación siguen
comparándose. El preflight y el lector nativo se prueban por separado.
Pasaron los 70 escenarios del paquete con UIKit y ZIP reales en simulador
iOS 26.5. La prueba de animación conservó el poster, el bucle con 14
fotogramas visibles distintos, la geometría y Reduce Motion; después se
eliminaron el simulador y los PNG temporales. El build Release iOS sin firma
terminó con código 0, sin avisos, y `file` identificó Mach-O `arm64e`.

Esta validación evita una reserva grande por una sustitución del PNG durante
la lectura de la caché. No autentica el origen de una caché alterada antes de
la validación: la comparación usa los hashes del manifiesto que ya poseía la
app. Tampoco prueba Apply ni Restore en un iPhone físico.
