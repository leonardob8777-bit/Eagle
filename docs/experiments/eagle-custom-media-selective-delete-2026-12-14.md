# Eliminación selectiva de medios propios

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-custom-media-stability-round-2026-12-14`, desde
`1f37f3f1`. Este corte conserva Island, Dock y Card Theme Gallery; no cambia
Apply, Restore, catálogos ni compatibilidad.

## Fallos reproducidos

`EagleCustomMediaDiskStore.delete(id:)` confirmaba la eliminación del activo
en `Library.json` y después usaba `FileManager.removeItem` sobre el medio y
la miniatura. Un fixture sustituyó ambos nombres justo después del commit
por un directorio con un archivo centinela y un symlink hacia otro archivo.
Antes del cambio, el test abortó en `Delete recursively removed a replacement
directory`: `removeItem` descendió al ocupante nuevo. El índice ya no incluía
el activo, pero su limpieza tocó datos ajenos.

La poda de borradores de importación hacía `lstat` de un archivo y luego
llamaba a `FileManager.removeItem` por nombre. Otro fixture sustituyó ese
nombre justo antes de borrar; antes del cambio, la poda contó el sustituto
como eliminado y borró el directorio. Ambos fixtures ejercitan los métodos
productivos con una inyección síncrona acotada al punto de carrera.

## Corrección

Delete captura `dev+ino` de cada archivo regular directo antes de escribir
el índice y usa el helper existente `EagleOwnedFileIdentity.removeIfOwned`
después. Si uno de los nombres cambia, el índice queda sin el activo y el
ocupante nuevo permanece. Una limpieza fallida puede dejar un huérfano,
recuperable por la poda posterior; nunca provoca un borrado recursivo.

La poda reutiliza el `stat` ya obtenido y el mismo helper. Conserva sus
límites de 256 entradas y ocho eliminaciones por pasada, el filtro de sesión
y la protección del archivo entregado por PhotosPicker. También omite
enlaces duros. Los callbacks opcionales en los dos métodos solo permiten
inyectar la sustitución de forma determinista en los fixtures; las llamadas
de la app usan el comportamiento por defecto.

El helper comprueba identidad antes de `unlink`, pero POSIX no hace atómica
esa comparación con el borrado si un actor puede escribir simultáneamente
en el directorio. `unlink` sí evita recorrer un directorio sustituto; no se
presenta este cambio como protección completa frente a un proceso malicioso
con acceso al contenedor privado.

## Validación

`verify_eagle_custom_media_store.py` y
`verify_eagle_custom_media_offset_video.py` se ejecutaron rojos con la
limpieza anterior y verdes con el código corregido. Comprueban alternar
medio/miniatura entre directorio y symlink, conservar los archivos ajenos,
retirar la entrada de `Library.json`, y mantener la eliminación normal y los
límites de poda. También pasaron las pruebas de concurrencia, instantánea de
foto, puerta de borrado activo y galería Card. La compilación Release iOS
arm64e sin firma terminó correctamente.

Estas pruebas locales no demuestran que una personalización esté aplicada o
restaurada en SpringBoard. No se generó IPA.
