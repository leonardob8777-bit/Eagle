# Extracción acotada de paquetes de fondos

Los `.tendies` admiten hasta 120 MiB comprimidos, 256 MiB por entrada y
1,2 GiB expandidos. La ruta anterior llamaba `ZipArchive.extract(entry)` y
construía un `Data` con cada entrada completa antes de escribirla. Una sola
imagen de 256 MiB podía elevar mucho la memoria de Eagle durante la importación.

`ZipArchive.extract(_:to:)` conserva la validación de límites, tamaño y CRC,
pero infla en bloques de 64 KiB a un archivo temporal del mismo directorio.
Solo renombra el archivo al destino cuando la entrada completa coincide con
su tamaño y CRC declarados. Si falla la lectura, inflación, escritura o CRC,
el destino anterior permanece y se elimina el temporal. El extractor de
`.tendies` utiliza esta ruta; las APIs `Data` de paquetes pequeños se conservan.
El modo del archivo final coincide con `Data.write(.atomic)` bajo el mismo
`umask`, para no quitar permiso de lectura al moverlo a PosterBoard.

El fixture `verify_zip_extract_streaming.py` genera una entrada deflate de
128 MiB de salida, una entrada almacenada y un ZIP corrupto. Compila el lector
real, comprueba tamaño, contenido de muestras, destino intacto tras el fallo y
ausencia de temporales. En este Mac registró menos de 4 MiB de RSS justo tras
la extracción grande; la lectura de muestras y el resto del fixture se miden
por separado. También pasan los verificadores existentes del escritor ZIP y
del instalador Tendies. Esto reduce memoria en código local; no demuestra la
instalación visible de un fondo en un iPhone ni sustituye medir disco y batería.

La ruta sigue reteniendo el ZIP comprimido, acotado a 120 MiB, en `Data`.
La extracción puede consumir hasta el límite de almacenamiento expandido;
errores de disco se propagan y el directorio temporal de la operación se
elimina. No se cambiaron permisos de PosterBoard ni rutas nativas.
