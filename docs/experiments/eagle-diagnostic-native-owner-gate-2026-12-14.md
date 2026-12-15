# Puerta para un dueño único del log nativo

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-logger-native-identity-2026-12-14`, basada en `d7c8a97f`.
Este corte no cambia EagleSources, no construye IPA y no ejecuta Prepare.

## Cadena productiva examinada

`pe_log()` de DarkSword escribe `"(ds) ..."` mediante su descriptor estático y
después llama a `g_log_callback`. El callback configurado por
`EagleDarkSwordPrepareEngine` envía la línea a `enqueueDSLog()`, y
`consumePrepareDiagnostics()` termina llamando a `globallogger.log()`. Esta
última función escribe de nuevo la línea en `eagle.log`, además de actualizar
la interfaz. `utils_log_file()` dispone de otro descriptor estático y no usa
ese callback. Los dos escritores nativos obtienen su primer descriptor con
`EagleOpenNativeLogFile()` por nombre de archivo; el pin `dev+ino` del logger
Swift no se les comunica.

El [laboratorio nativo](../../scripts/lab_diagnostic_native_owner.py) extrae
las funciones reales `pe_log_file_fd`, `pe_log_file_write`, `pe_log` y
`utils_log_file` de los dos archivos de producción. Comprueba el orden
escritura/callback y que la ruta Swift inspeccionada termina en
`globallogger.log()`. Solo sustituye la búsqueda del directorio Documents por
una carpeta temporal y representa el último escritor Swift con un descriptor
propio. Compila y ejecuta los helpers con Foundation en un proceso macOS
descartable; no ejecuta el exploit.

`python3 -B scripts/lab_diagnostic_native_owner.py` pasó dos escenarios:

- Con el archivo intacto, una línea `pe_log` aparece dos veces y una línea
  `utils_log_file` aparece una vez en el mismo archivo.
- Si el nombre `eagle.log` se sustituye después de abrir el descriptor Swift
  y antes del primer uso nativo, el callback escribe en el inode original,
  mientras ambos escritores nativos abren y escriben el sustituto. La línea
  DarkSword queda dividida entre dos archivos y la de utils solo en el nuevo.

La prueba modela el callback final mediante un descriptor temporal; no invoca
el logger Swift productivo ni prueba una frecuencia concreta de duplicados en
un iPhone. La inspección de fuente determina por qué ese escenario es posible
en el producto. El parche anterior de identidad protege solo la reapertura
del logger Swift, por lo que este resultado no lo invalida ni cierra la puerta.

## Condiciones para conectar un sink único

1. La rotación inicial de `eagle.log` debe terminar antes de entregar el
   descriptor al código nativo. Los dos escritores nativos deben recibir una
   capacidad del dueño del archivo y dejar de abrir por pathname.
2. Archivo, `clear()`, captura stdout/stderr, `stopcapture()` y cierre ambiguo
   necesitan un mismo ciclo de vida y orden de escrituras, con resultado
   visible si se pierde persistencia. El callback debe seguir alimentando
   Prepare/UI sin duplicar el registro persistido.
3. La ruta de fallo debe conservar diagnósticos: si el sink no está disponible,
   una línea nativa no puede desaparecer silenciosamente. Hay que probar
   tanto la recuperación del archivo como el caso de `host` ausente en el
   callback, que hoy deja la escritura nativa como respaldo.
4. Los fixtures deberán ejecutar las funciones reales con rotación,
   sustitución del pathname, concurrencia, borrado, parada/reapertura, fallo
   de escritura y entrega visual. Después se requiere build arm64e y prueba
   física de Prepare/lectura de logs. Hasta entonces, el sink experimental no
   debe sustituir los escritores actuales.

No se modificaron las matrices de iOS ni se amplió la compatibilidad.
