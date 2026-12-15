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
altera el parser compartido, el límite de descriptores, la expansión, el
instalador ni la admisión de dispositivos. El rechazo sucede antes de crear
la carpeta temporal o publicar un descriptor.

`verify_tendies_entry_limit.py` construye dos ZIP reales: uno de 4.096
directorios sin descriptor, que llega hasta `noDescriptors` y limpia su
temporal, y otro de 4.097 entradas cuyo primer nombre es un centinela de
extracción. Antes del cambio, este último también llegaba a `noDescriptors`;
después devuelve `ZIP entry count exceeds the import limit` sin visitar el
centinela. Pasaron además `verify_tendies_installer.py` y
`verify_eagle_archive_boundary.py`. Son pruebas de host; no prueban instalación
ni restauración en un dispositivo físico.
