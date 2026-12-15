# Límite de lectura para composiciones guardadas

`EagleCompositionStore` guardaba hasta ocho composiciones con miniaturas, pero
leía `Matches.plist` de Eagle o Lara con `Data(contentsOf:)` sin límite. Una
entrada dañada, enorme o sustituida entre comprobación y apertura podía
consumir memoria del actor principal o seguir un enlace simbólico. Las
lecturas posteriores a la migración tenían la misma segunda apertura por
ruta.

La lectura usa ahora `EagleBoundedDownloadedData.read` con un máximo de
64 MiB, `O_NOFOLLOW` y comprobación del archivo realmente abierto. El mismo
límite cubre las verificaciones de la copia importada y la publicación de un
guardado nuevo. Si el archivo de Eagle está presente pero es inválido, la
copia de Lara no vuelve a ocupar su lugar. Los datos heredados dentro del
límite conservan exactamente sus bytes durante la migración. `O_NOFOLLOW`
protege el archivo final; no inmoviliza los directorios padre frente a una
sustitución concurrente.

`verify_composition_store.py` pasó 21 escenarios de archivos temporales y
cuatro etapas entre procesos. Incluye la comparación con la implementación
congelada, una miniatura con campos futuros, un enlace a un plist válido y
un archivo disperso de 64 MiB + 1 byte. No se probó un archivo histórico real
de más de 64 MiB: quedaría bloqueado con error de almacenamiento y requeriría
una recuperación manual sin sobrescribirlo. La prueba no ejecuta el iPhone.
Desde que se añadió Composer, su generador produce como máximo ocho
miniaturas JPEG de 1600 píxeles por lado; esto respalda el margen para el uso
normal, pero no certifica todos los plists históricos o modificados fuera de
Eagle.
