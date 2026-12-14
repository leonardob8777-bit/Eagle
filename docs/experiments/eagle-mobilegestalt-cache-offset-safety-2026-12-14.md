# MobileGestalt: offsets comprobados antes de editar CacheData

El lector anterior de `findcachedataoff.m` abortaba si no aparecía
`libMobileGestalt.dylib`. Si faltaban la clave o su referencia en `__const`,
seguía usando un puntero sin coincidencia; además, `strlen` y la lectura a
`+0x9a` no estaban acotadas por las secciones. OTA mantenía un segundo parser
con un `strcmp` sobre una cadena que podía no terminar dentro de `__cstring`.
Un cambio de layout de la biblioteca podía cerrar Eagle o producir un offset
equivocado para una escritura de `CacheData`.

El parser compartido exige una cadena terminada y una coincidencia completa,
encuentra su referencia dentro de `__AUTH_CONST` o `__DATA_CONST`, y solo lee
el offset codificado si el registro completo cabe en la sección. Devuelve
`-1` cuando no puede resolverlo. El lector OTA usa ahora la misma función.
El handle de `dlopen` se cierra cuando existe; se sigue buscando entre las
imágenes cargadas aunque `dlopen` falle, y se conserva la comparación de
prefijo de ruta que empleaba la implementación previa.

Los controles de iPadOS UI e Internal Features validan el offset frente al
tamaño de `CacheData` al construir su `Binding` y otra vez antes de cada
lectura o escritura. Si no hay offset válido, quedan deshabilitados y no
modifican las otras claves del plist. El resto de opciones de MobileGestalt
mantiene su ruta y la restauración existente.

`verify_mobilegestalt_cache_offset.py` compila y ejecuta el parser real con
secciones de prueba: referencia válida, clave ausente, prefijo, referencia de
otra clave, sección constante truncada, cadena sin terminador, sección
ausente y clave demasiado larga. Pasan además los verificadores de acceso y
documento MobileGestalt y de OTA. La compilación Release iOS `arm64e` sin
firma pasó en la rama integrada.

Esto comprueba límites y construcción. No confirma que los offsets de
`libMobileGestalt.dylib` correspondan a los valores esperados en todas las
builds de iOS, ni prueba una aplicación o restauración en un iPhone. Para
cada build nueva, la lectura del valor, Apply y Restore necesitan prueba
física antes de anunciar ese efecto como compatible.
