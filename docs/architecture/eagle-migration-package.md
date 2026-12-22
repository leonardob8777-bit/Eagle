# Paquete local de migración de identidad

`EagleMigrationArchive` transporta un snapshot ya preparado del contenedor de
Eagle. El adaptador de migración decide qué datos capturar y cuándo publicar
las raíces y preferencias; este codec nunca modifica una instalación existente.

## Formato y límites

- ZIP32 sin compresión, usando el writer existente, con `Manifest.json` y
  `Payloads/<UUID>.bin`. Los originales ocultos se conservan como rutas en el
  manifiesto y bytes de payload, sin depender de la enumeración de ocultos
  del writer ZIP.
- Manifiesto versión 1, máximo 8 MiB; incluye identificador y home de origen,
  fecha, directorios, y por archivo ruta relativa, tamaño, SHA-256 y chunks.
- Archivos lógicos dentro de `Documents`, `Library/Application Support` y
  `Library/Caches`, además de `Preferences.plist` obligatorio. Se conservan
  directorios y archivos vacíos. No se siguen enlaces ni se aceptan archivos
  especiales en el snapshot.
- Máximo 3 GiB tanto de bytes lógicos como del paquete resultante, chunks de
  hasta 64 MiB, 16.384 archivos, 16.384 directorios y 32.768 chunks. El exceso
  rechaza la operación; no exporta un subconjunto silenciosamente.
- Los SHA-256 detectan alteraciones y errores de copia. El paquete no está
  cifrado ni autentica a su autor; contiene datos privados y originales que
  el usuario debe guardar en un lugar de confianza.

## Publicación y memoria

El export comprueba identidad/tamaño/fechas del inventario antes y después de
copiar, verifica cada archivo al dividirlo, usa el writer ZIP compartido,
sincroniza el paquete terminado y publica sin reemplazar un destino existente.
Los cambios compartidos al writer añaden únicamente `nonisolated` al writer
y sus helpers de I/O, para poder llamarlos fuera del actor principal; sus
cuerpos y formato no cambian.

La entrada se copia con el lector acotado existente a un inode privado que
se desvincula y mapea en solo lectura. Al terminar cada chunk se reemplazan
únicamente las páginas de ese mapa propio por el mismo mapeo limpio. Esto
mantiene RSS acotado en Darwin, donde `MADV_DONTNEED` no liberó residencia
en la prueba de más de 1 GiB. No se hace esta operación sobre un `Data`
arbitrario ni sobre el archivo del usuario.

El import valida el sobre ZIP almacenado, tipos de archivo, nombres, suma de
bytes, paths, colisiones, manifiesto exhaustivo y hashes antes de publicar.
Reconstruye todo en staging y sólo al terminar lo renombra a un destino que
debe estar ausente. Un fallo o cancelación no publica ese destino. La
transacción posterior entre varias raíces y UserDefaults, su journal y la
recuperación tras interrupción pertenecen al adaptador de migración.

El espacio temporal puede incluir snapshot, chunks, paquete, copia estable
de entrada y reconstrucción. El adaptador debe comprobar espacio suficiente
y conservar la app anterior y la exportación hasta validar la migración.

## Verificación

`verify_eagle_migration_archive.py` ejecuta el codec productivo en archivos
temporales: 64 MiB + 123 bytes, dos chunks, originales ocultos, preferencias,
vacíos, destino ya ocupado, enlaces, CRC/hash alterados, paths absolutos y
traversal, metadatos inválidos, duplicados, colisiones de mayúsculas, entradas
extra, atributos de symlink y cambio del snapshot después de copiarlo.

Con `EAGLE_MIGRATION_LARGE_TEST=1`, el roundtrip de 1.073.741.947 bytes pasó
con un pico de RSS aproximado de 73 MiB. El primer diseño basado únicamente
en `MADV_DONTNEED` no pasó ese límite de memoria y fue reemplazado.

Pasaron además los cuatro gates ZIP existentes: streaming, estabilidad,
extracción streaming y fallo de lectura de origen. El codec y sus dependencias
pasaron typecheck iOS 16 arm64e, concurrencia completa y avisos como errores.
Estas son pruebas de host/compilación, no una migración física entre apps.
