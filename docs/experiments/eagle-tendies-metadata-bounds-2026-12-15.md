# Límite de metadatos al importar `.tendies`

La importación ya limitaba el ZIP comprimido a 120 MiB, la expansión total a
1,2 GiB, los registros a 4096 y los descriptores a 64. Sin embargo,
`randomize` cargaba cada `Wallpaper.plist` y `userInfo` completo y conservaba
todas las versiones reescritas en memoria hasta terminar el descriptor.
Un paquete dentro del límite global podía agotar memoria con esos metadatos.

Eagle limita ahora cada plist de esos dos nombres a **32 MiB**, tanto al leer
como después de serializarlo, y limita a **128 MiB** la suma de metadatos que
se reescribirán en un descriptor. El tamaño declarado de cada entrada ZIP se
comprueba antes de extraerla; el lector también comprueba el tamaño real de
un archivo ya extraído. Si se supera una cuota, se aborta antes de publicar
ninguna reescritura o el nuevo identificador del descriptor. Los archivos de
imagen y video conservan sus límites anteriores. Los metadatos antiguos que
no se pueden interpretar siguen omitiéndose uno a uno como antes.

`verify_tendies_metadata_bounds.py` pasó con un plist pequeño válido, una
entrada ZIP sobredimensionada, un plist sobredimensionado ya extraído y cinco
plists cuyo total excede el límite sin alterar el primero. Pasaron también
`verify_tendies_installer.py`, `verify_tendies_entry_limit.py` y
`verify_tendies_explicit_route.py`. Estas pruebas usan archivos locales; no
acreditan la aplicación ni Restore de PosterBoard en un dispositivo.
