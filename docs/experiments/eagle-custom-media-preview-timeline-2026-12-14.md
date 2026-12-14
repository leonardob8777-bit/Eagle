# Vista previa de videos con hueco inicial

Algunos videos editados comienzan con un intervalo sin fotogramas. Import y el
renderizador PNG de Dock/Island ya toman el primer tiempo válido mediante
`EagleCustomMediaVideoTimeline.firstFrameSecond`; la vista previa anterior
construía `AVPlayerLooper` desde el segundo cero. Podía mostrar negro o un
segmento distinto del que Apply prepararía.

La vista previa carga de forma asíncrona la duración y la pista del archivo
guardado. Reutiliza el mismo primer tiempo y la duración del bucle de 17
fotogramas a 6 FPS. El rango se limita a la duración real cargada y a la
duración guardada; se rechaza uno vacío o cuya duración supere los 30 segundos
aceptados durante la importación. Al cambiar de archivo o cerrar la
vista se cancela la carga y se sueltan los elementos del reproductor. La
preferencia de movimiento reducido y el estado de reproducción se conservan.

`verify_eagle_custom_media_offset_video.py` crea un MOV con un hueco inicial,
comprueba que el rango empieza en el mismo tiempo que el primer fotograma de
Apply y crea un `AVPlayerLooper` real que acepta el rango. La prueba de marcos
existente cubre la salida PNG. Ninguna prueba de este cambio demuestra el
efecto de Dock/Island ni la restauración en SpringBoard; iOS 26 sigue con la
puerta de Apply cerrada hasta la validación física correspondiente.
