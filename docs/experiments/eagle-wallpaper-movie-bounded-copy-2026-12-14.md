# Copia acotada de videos de fondos animados

Rama aislada `experiment/eagle-wallpaper-bounded-copy-2026-12-14`, creada
desde `4eff2b03` de la integración de estabilidad.

`EagleWallpaperMovie.importedCopy` rechazaba un video mayor de 512 MiB antes
de copiarlo, pero `FileManager.copyItem` podía consumir más almacenamiento si
el archivo de PhotosPicker crecía durante la operación. Además, el `catch`
eliminaba el nombre de destino incluso cuando una colisión impedía crear una
copia propia.

La importación ahora reutiliza `EagleBoundedDownloadedData.copyLocalFile`:
abre el origen sin seguir el enlace final, exige archivo regular, copia por
bloques hasta el tamaño abierto (máximo 512 MiB), rechaza bytes adicionales y
crea el destino de forma exclusiva. El helper limpia solo una copia que él
creó. El importador conserva la verificación de tamaño original y el lease
que borra el borrador al dejar de usarse. Si el tamaño cambió entre la primera
comprobación y la copia, rechaza el borrador creado.

`verify_wallpaper_draft_lifecycle.py` compila y ejecuta el importador real.
Comprueba copia válida y lease, rechazo de archivos vacíos y sobredimensionados,
origen y destino symlink, colisión con un archivo ya existente, y eliminación
de una copia cuyo tamaño no coincide con el inicial. También conserva los
borradores activos y archivos ajenos durante la poda existente. Pasó en macOS;
falta la prueba de PhotosPicker y reproducción en iPhone.

Este corte no cambia la poda. Las listas de Caches/Documents se materializan
sin límite antes de importar; conviene hacer una poda incremental con un
presupuesto de entradas y borrados en un cambio separado, comprobando la
identidad del archivo fuente y la ruta raíz antes de borrar.
