# Lectura acotada del índice de medios propios

## Riesgo

`EagleCustomMediaDiskStore.load()` comprobaba que `Library.json` fuese un
archivo regular de hasta 256 KiB y después lo abría de nuevo por ruta con
`Data(contentsOf:)`. Una sustitución entre ambos pasos podía hacer que la
segunda apertura leyera un archivo mayor o siguiera un enlace simbólico. El
índice gobierna la biblioteca local de fotos y videos de Dock, Island y Card.

## Cambio

La segunda apertura usa `EagleBoundedDownloadedData.read(at:maximumBytes:)`,
que abre con `O_NOFOLLOW`, lee desde el descriptor abierto y comprueba el
tamaño real antes y después de leer. Conserva el límite de 256 KiB, el
formato JSON y las validaciones de cada medio. Si la apertura o lectura
falla, `load()` devuelve `libraryUnavailable` y no autoriza limpieza de
huérfanos desde un índice incompleto. El mismo límite se usa al publicar el
índice.

## Comprobación y límite

Pasaron `verify_eagle_custom_media_store.py` y
`verify_eagle_custom_media_store_concurrency.py` con el Store real: guardado,
edición, borrado selectivo, rechazo de enlaces, limpieza acotada y dos
guardados concurrentes. La propiedad de lectura acotada procede del helper
ya utilizado para archivos locales; no se reprodujo una carrera adversaria
entre la comprobación y la segunda apertura en un iPhone. No se cambió Apply
ni Restore del sistema.
