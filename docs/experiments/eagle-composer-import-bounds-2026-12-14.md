# Importación acotada de fotos y videos en Eagle Composer

Rama aislada `experiment/eagle-composer-import-bounds-2026-12-14`, creada desde
`4eff2b03` de la integración de estabilidad. No altera Prepare, Apply,
Restore, los temas existentes ni la admisión de modelos o versiones.

Composer antes cargaba fotos con `loadTransferable(Data.self)`, sin límite
previo de bytes o dimensiones, y copiaba videos de PhotosPicker con
`FileManager.copyItem` antes de analizar fotogramas. Una fuente que creciera
durante la copia podía llenar el temporal. Si Photos cancelaba la entrega
después de crear el archivo, el `defer` del análisis nunca recibía la URL y
podía quedar un borrador.

Ahora foto y video usan `FileRepresentation` de importación y el copiador
acotado que Eagle ya utiliza para Custom Media. El video comparte el límite
de **512 MiB** de los fondos animados de Eagle; Composer solamente extrae
un fotograma y no guarda el video en la composición. La foto usa el mismo
techo de **512 MiB** de bytes comprimidos; así un ProRAW o panorama grande no
queda excluido por un límite inferior nuevo. ImageIO comprueba los metadatos
antes de decodificar: admite hasta 32 768 píxeles por lado y 256 millones de
píxeles en total. Este techo generoso acepta panoramas de 20 000 píxeles,
pero rechaza dimensiones absurdas que podrían agotar memoria al procesarse.
Decodifica una miniatura
orientada de hasta 4096 píxeles por lado en un trabajo concurrente antes de
pasarla al análisis visual. Foto y video mantienen su copia privada mediante
un lease; al soltar el último dueño se elimina, también si la selección se
cancela antes de completar el análisis. La ruta de copia no sigue symlinks,
no reemplaza un destino ocupado y detiene el crecimiento antes del límite.
Un cierre abrupto del proceso todavía puede dejar un archivo temporal de
Composer hasta que el sistema limpie `tmp`; este corte no borra archivos de
sesiones previas sin un inventario de propiedad comprobado.

`verify_eagle_composer_photo_import.py` ejecuta la transferencia y el
decodificador reales en macOS: cambia la fuente tras copiarla, comprueba
la miniatura acotada, acepta un panorama de 20 000 píxeles, rechaza una imagen
de 40 000 píxeles de ancho, una fuente dispersa de más de 512 MiB y un archivo
malformado, y revisa symlink, cancelación y limpieza.
`verify_eagle_composer_movie_import.py` ejecuta el tipo real de transferencia
con video válido, exceso de 512 MiB, symlink, cancelación, colisión del
copiador compartido, crecimiento de la fuente durante la copia y liberación
de lease. También comprueba los archivos
reales de Composer para iOS 16 con aislamiento de actor y advertencias como
errores mediante `swiftc -typecheck`. Las pruebas no abren PhotosPicker ni
renderizan en un iPhone.

`EagleComposerVideo.bestFrame` todavía solicita siete fotogramas de forma
asíncrona sin una compuerta de cancelación con respuesta exactamente una vez.
No se añadió `cancelAllCGImageGeneration` sin demostrar que la continuación
se resuelve una sola vez incluso si AVFoundation omite o retrasa callbacks.
La importación terminada no prueba que el efecto de Composer se haya aplicado
al sistema; esa validación permanece separada.
