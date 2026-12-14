# Publicación acotada de Custom Media

La foto o el video elegido ya se copia a un temporal privado durante la
importación. Al guardar un video en la biblioteca, `EagleCustomMediaDiskStore`
hacía una segunda copia con `FileManager.copyItem` después de comprobar el
tamaño inicial. Una fuente que creciera durante esa segunda copia podía
consumir almacenamiento sin el límite de 120 MiB definido para video.

La segunda copia usa ahora `EagleBoundedDownloadedData.copyLocalFile`, que
abre un archivo regular sin seguir enlaces, crea el staging de forma
exclusiva, copia por bloques y rechaza crecimiento y cancelación. Devuelve
la identidad del archivo creado. La biblioteca comprueba esa identidad y el
tamaño antes de publicar, y al fallar solo intenta borrar archivos cuya
identidad conserva. El índice y los recursos previos permanecen intactos si
la copia se rechaza. Fotos, GIF, ajustes, Delete y Restore mantienen sus
rutas existentes.

El fixture de la biblioteca hace crecer una fuente de 120 MiB cuando la
segunda copia está en curso. Comprueba que el guardado falla, el índice
anterior permanece y no queda un staging parcial. También pasan los checks
de escrituras simultáneas, descargas acotadas y borradores de fondos.

La comprobación de identidad y el borrado no son una operación atómica ante
un actor que pueda sustituir rutas dentro del contenedor privado. Un fallo de
escritura de los pocos bytes de miniatura todavía puede dejar un huérfano
pequeño para la reclamación posterior; no se borra una ruta ajena sin prueba
de propiedad. Estas pruebas no ejecutan PhotosPicker, Apply ni Restore en un
iPhone físico.
