# Tamaño de fotogramas JPEG de fondos

`AnimatedWallpaperBuilder` recibe `targetSize` en píxeles. La ruta PNG ya
creaba su renderer con escala 1; la ruta JPEG usaba la escala predeterminada
de la pantalla. En una pantalla con escala 3 podía generar fotogramas de
ancho y alto triple, con nueve veces más píxeles que los indicados por
`targetSize`. Esto aumentaba memoria, espacio y trabajo de codificación para
fondos fijos y animados.

La ruta JPEG ahora fija escala 1 y formato opaco antes de dibujar. El fixture
`verify_wallpaper_builder.swift` decodifica todos los JPEG generados y exige
64 × 96 píxeles para un destino de 64 × 96; también comprueba fondos fijos,
video, borradores y cancelación. Pasó en el Simulator iOS 26.5 ya iniciado.

Dos ejecuciones previas contra un Simulator temporal agotaron el tiempo:
primero `simctl spawn` durante la inicialización de UIKit/Metal y luego
`simctl bootstatus` durante la migración del sistema. Una muestra de pila de
la primera ejecución ubicó la espera en VideoToolbox/Metal, fuera del
constructor de Eagle. El script permite `EAGLE_TEST_SIMULATOR=<UDID>` para
usar un Simulator ya arrancado sin cerrarlo ni borrarlo; esa ejecución pasó.
No es una prueba de aplicación o restauración de un fondo en iPhone.
