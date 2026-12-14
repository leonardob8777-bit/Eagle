# Resolución de kernelcache sin descarga implícita

Fecha: 14 de diciembre de 2026. Rama aislada:
`experiment/eagle-kcache-no-implicit-download`.

Los cuatro llamadores de `dlkcache()` ya publican un kernelcache antes de
resolver offsets: tres llaman a `fetchkcache()` y el cuarto valida el archivo
que acaba de importar `EagleKernelCachePublication.importFile()`. Si el nombre
activo faltaba, `dlkcache()` antes llamaba a `grab_kernelcache(outpath)`.
Esa ruta no era una opción de descarga explícita de la interfaz: podía
activarse si otro proceso retiraba el archivo entre publicación y resolución.

`dlkcache()` ahora falla sin iniciar red si el nombre falta. Conserva la
comprobación de archivo regular, enlace único e identidad de nombre/descriptor
antes de XPF, y conserva la resolución, preferencias y formatos admitidos de
un archivo publicado. Un enlace simbólico colgante también se rechaza.

`verify_kernelcache_resolve_identity.py` ejecuta la función nativa real con
archivos temporales y XPF simulado: ausencia y enlace colgante no arrancan XPF
ni alteran preferencias; archivos equivalentes a captura e importación sí
llegan a XPF; FAT y Mach-O legados conservan su admisión. También pasaron las
pruebas enfocadas de arranque, importación, publicación, reserva y limpieza de
preferencias. Estas pruebas no ejecutan XPF sobre un iPhone.

En el primer corte, `libgrabkernel2.dylib` y su encabezado permanecían en el
repositorio aunque ya no quedaba una llamada ejecutable a
`grab_kernelcache()` en los fuentes de Eagle. El código público de la
biblioteca obtiene la entrada remota completa como `NSData`; darle otro
pathname no habría acotado su pico de memoria.

**Seguimiento del 14 de diciembre:** el cambio probado primero en
`experiment/eagle-remove-libgrabkernel2` retiró el binario y encabezado
huérfanos, su enlace, copia y firma en Xcode, y su requisito de firma en el
empaquetador. Conserva `libxpf.dylib` y los avisos de procedencia. El
empaquetador rechaza una copia antigua o un `LC_LOAD_DYLIB` residual; el
verificador `verify_no_grabkernel_dependency.py` comprueba el proyecto y un
`Eagle.app` recién compilado con `--app`. Pasaron builds limpios Release normal
y privado A18, ambos `arm64e`; el verificador encontró `libxpf` y no encontró
`libgrabkernel2` ni en el bundle ni en los comandos de carga. El script de IPA
se comprobó estáticamente, pero no se creó un IPA ni se probó su firma final.

La descarga explícita por firmware necesitaría selección y comprobación de
board/build, límite de red y memoria, publicación con recibo y validación de
XPF antes de activarse. Este cambio no abre una ruta nueva para iOS 26 ni
demuestra Prepare, Apply o Restore físico.
