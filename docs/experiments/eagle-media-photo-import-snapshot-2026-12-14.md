# Instantánea acotada para fotos y GIF de PhotosPicker

Rama aislada `experiment/eagle-photo-import-snapshot-2026-12-14`, basada en
`e389cc6d` de la integración de estabilidad.

Antes, ImageIO leía la foto por el URL temporal recibido de PhotosPicker y,
en el caso GIF, `Data(contentsOf:)` volvía a abrir ese URL después de validar
fotogramas y miniatura. Un cambio del archivo entre ambas lecturas podía hacer
que los bytes guardados no coincidieran con los validados. La segunda lectura
tampoco tenía un límite de bytes durante la carga.

Ahora `EagleCustomMediaPhotoSnapshot.capture` conserva la comprobación de
archivo regular y tamaño, crea una copia privada con el copiador acotado que
ya utiliza el video y comprueba que la longitud coincide. ImageIO, la
miniatura y los bytes GIF leen esa misma copia. El archivo temporal vive hasta
que termina la decodificación, aun si hay una suspensión `async`, y se elimina
al acabar o fallar. La poda incremental reconoce `.img` de sesiones anteriores
para recuperar copias que quedaron tras un cierre abrupto.

El límite de entrada sigue siendo 24 MiB para fotos y 12 MiB para GIF; la
copia agrega hasta 24 MiB de almacenamiento temporal por importación activa.
El lector GIF utiliza memoria acotada a 12 MiB. Una fuente que cambia durante
la copia se rechaza por tamaño distinto o por el control de bytes adicionales;
el código no presupone que una vista previa sea un efecto del sistema.

`verify_eagle_custom_media_photo_snapshot.py` compila el importador real y
decodifica un GIF y una foto PNG tras reemplazar cada fuente original por
bytes inválidos. Comprueba que el GIF guardado coincide exactamente con el
snapshot, que se genera una foto válida, que se rechaza una fuente mayor de
24 MiB y que la copia se elimina tras el uso. También verifica la poda de
un `.img` anterior sin tocar uno de la sesión activa. Pasó en macOS; falta
prueba física de PhotosPicker e impacto de memoria/batería en iPhone.
