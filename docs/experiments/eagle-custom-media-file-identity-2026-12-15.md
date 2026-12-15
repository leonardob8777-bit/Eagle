# Identidad de archivos de Custom Media

`EagleCustomMediaDiskStore.load()` comprobaba tamaño y symlinks de los
archivos guardados, pero aceptaba hardlinks. Un nombre externo podía compartir
el mismo inode y modificar una foto, miniatura o `Library.json` después de que
Eagle los considerara privados. El índice también se medía y leía mediante
dos aperturas distintas.

Ahora el índice se abre una sola vez con `O_NOFOLLOW`, se limita a 256 KiB y
se lee del mismo descriptor. Tanto el índice como los archivos de medios y
miniaturas deben ser archivos regulares con un solo enlace. Un enlace ajeno
deja la biblioteca bloqueada sin borrar los archivos originales; al restaurar
los nombres privados, la biblioteca vuelve a cargar.

El fixture nuevo rechaza hardlinks en las tres posiciones. Compilado contra
el código anterior, falla exactamente en `Hardlinked media must be rejected`.
Con el cambio, `verify_eagle_custom_media_store.py` y
`verify_eagle_custom_media_store_concurrency.py` pasan, y los tres archivos
productivos pasan typecheck para arm64e iOS 16.

El descriptor del índice fija su inode durante la lectura. Los medios todavía
se entregan por URL a ImageIO/AVFoundation y deben conservar las validaciones
de formato y tamaño del renderer; esta prueba no demuestra un efecto aplicado
ni restaurado en un iPhone.
