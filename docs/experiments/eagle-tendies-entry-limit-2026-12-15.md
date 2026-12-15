# Límite de entradas en paquetes `.tendies`

`EagleTendiesPackage.withDescriptors` comprobaba los 120 MiB comprimidos y
1,2 GiB expandidos, pero construía `ZipArchive` sin límite de registros. El
lector reservaba una entrada y una clave de mapa por cada registro central.
El máximo de 64 descriptores se comprobaba después de extraer el paquete.
Un ZIP pequeño con miles de entradas vacías podía consumir tiempo, memoria y
espacio temporal antes de llegar a ese límite.

Una lectura del espacio de trabajo local encontró 2.028 rutas `.tendies`:
2.022 se pudieron abrir como ZIP y seis no. El máximo entre
los legibles fue de 93 entradas. Esta muestra incluye copias y paquetes de
otros proyectos; no demuestra compatibilidad con todos los paquetes de la
comunidad. El techo de 4.096 entradas deja margen para esta muestra, pero un
paquete futuro que lo supere recibirá un error explícito antes de extraerse.

El cambio pasa `maximumEntries: 4096` al lector ZIP solo desde Tendies. No
altera el parser compartido, el límite de descriptores, la expansión ni la
admisión de dispositivos. El rechazo sucede antes de crear
la carpeta temporal o publicar un descriptor.

`verify_tendies_entry_limit.py` construye dos ZIP reales: uno de 4.096
directorios sin descriptor, que llega hasta `noDescriptors` y limpia su
temporal, y otro de 4.097 entradas cuyo primer nombre es un centinela de
extracción. Antes del cambio, este último también llegaba a `noDescriptors`;
después devuelve `ZIP entry count exceeds the import limit` sin visitar el
centinela. Pasaron además `verify_tendies_installer.py` y
`verify_eagle_archive_boundary.py`. Son pruebas de host; no prueban instalación
ni restauración en un dispositivo físico.

## Mensaje visible al usuario

Sin traducción en `TendiesInstaller`, el `ZipError.corruptArchive` de este
límite llegaba a `EagleWallpaperGalleryStore` como error genérico. El
instalador ahora convierte **solo** el motivo exacto
`ZIP entry count exceeds the import limit` en
`EagleWallpaperError.tooManyArchiveEntries`. El mensaje explica que el paquete
supera 4096 archivos o carpetas y propone elegir uno más pequeño. Se añadieron
las frases en inglés, español, chino, ruso y vietnamita. Los demás errores ZIP
mantienen su propagación anterior.

La prueba del instalador incluye un paquete de 4097 registros y verifica que
el acceso a PosterBoard no comienza, que cada idioma muestra su frase y que
un ZIP malformado conserva su error original. No se cambian los efectos ni la
compatibilidad del motor.

Pasaron `verify_tendies_installer.py`, `verify_tendies_entry_limit.py`,
`verify_eagle_archive_boundary.py`, `verify_eagle_vietnamese.py` y
`verify_eagle_localization.py`. El validador de los tres diccionarios registró
1481 claves por idioma, la nueva clave una vez y ningún duplicado. La prueba
del instalador compila el servicio real y las tablas de idioma; estas pruebas
de host no verifican la vista ni la instalación en un iPhone.
