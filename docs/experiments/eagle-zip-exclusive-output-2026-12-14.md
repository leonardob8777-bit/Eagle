# Archivo temporal exclusivo para el creador ZIP

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-zip-exclusive-output-2026-12-14`, desde `65d8a87a`.
El creador ZIP se usa en la exportación de App Decrypt. No cambia el formato
del archivo, la selección de apps, las matrices de iOS ni el motor.

## Cambio

El escritor ya procesaba fuentes por bloques de 64 KiB, limitaba ZIP32 y
publicaba el archivo terminado mediante `rename`. Sin embargo, creaba el
temporal con `FileManager.createFile` y después lo volvía a abrir por nombre
con `FileHandle(forWritingTo:)`. Si otra entidad con acceso al directorio
sustituía el nombre entre ambas operaciones, el segundo open podía escribir
un archivo distinto. La limpieza con `removeItem` también podía borrar un
ocupante nuevo bajo el nombre temporal. No se observó este ataque en un
iPhone; el directorio normal de staging es privado y usa un lease.

Ahora el temporal se abre con `O_CREAT|O_EXCL|O_NOFOLLOW` y modo `0600`. El
escritor conserva ese descriptor hasta terminar. Antes del rename compara el
archivo bajo el nombre temporal con el `dev+ino` original, el tipo, número
de enlaces y longitud escrita. Si no coinciden, aborta sin reemplazar el IPA
de destino. En error, solo intenta eliminar el temporal si el nombre todavía
designa al archivo creado por esta operación.

Estas comprobaciones no hacen atómica la secuencia entre el último `lstat`
y `rename`, ni protegen de un actor con escritura concurrente dentro del
directorio privado. La solución completa para ese adversario necesitaría una
capacidad del directorio y una publicación que fije el inode, o hacer que
solo el dueño de la exportación tenga acceso a ese directorio. Este cambio
endurece la ruta existente sin prometer esa propiedad.

## Evidencia local

Pasaron `verify_zip_streaming.py` (ZIP de 128 MiB legible con nombre UTF-8 y
RSS acotado), `verify_zip_source_read_failure.py`, `verify_zip_stability.py`,
`verify_eagle_archive_boundary.py` y `verify_app_decrypt_access.py` sobre la
rama aislada. Son fixtures macOS y de fuente; falta una exportación física
de una app en iPhone. No se generó IPA de Eagle.
