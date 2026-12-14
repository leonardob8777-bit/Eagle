# Recibo de propiedad del respaldo durante captura automática

Rama aislada `experiment/eagle-kcache-backup-receipt`, derivada de
`4cb4bb97` de la integración. La captura automática conservaba un `Bool` de
éxito de `parkExisting()` y llamaba a `discardBackup()` después de publicar.
Si no había archivo activo ni respaldo en el instante de la comprobación,
`parkExisting()` devolvía éxito. Un segundo escritor podía crear
`.eagle-previous` antes de la publicación y la captura lo borraría aunque no
perteneciera a ese intento.

`parkExistingForCapture()` devuelve ahora tres estados: `true` si esta llamada
movió el activo a `.eagle-previous`, `false` si no había activo ni respaldo y
`nil` si no puede aparcar o encuentra un respaldo anterior. El adaptador
DarkSword conserva ese recibo durante `publish()` y descarta el respaldo
únicamente cuando `true` indica que esta captura lo aparcó. La importación
manual sigue usando su propio recibo y conserva el comportamiento anterior.

`verify_kernelcache_publication.py` ejecuta el helper Swift real en archivos
temporales y añade un escritor simulado que crea el respaldo después de la
comprobación de ausencia y antes de publicar. Comprueba que el archivo activo
nuevo se publica y que el respaldo recién llegado conserva sus bytes. Pasan
también los fixtures de importación manual, límite de captura, exclusión de
operaciones y capacidad del motor. No se ejecutó Xcode ni iPhone en esta rama.

**Límite:** cuando sí se aparca un activo, otro escritor aún podría sustituir
el pathname del respaldo antes de `discardBackup()`. No hay identidad de inode
atómica para el borrado; este cambio no cierra esa carrera ni la ventana de
publicación si falla el rename después de aparcar. En ese fallo se conserva
`.eagle-previous` y el reintento automático se detiene. Laboratorio ofrece
limpiar los datos o importar manualmente un archivo validado; todavía no
ofrece restaurar directamente ese respaldo. Tampoco resuelve la vida del vnode
redirigido, el backup eliminado antes de XPF ni la prueba física del efecto.
