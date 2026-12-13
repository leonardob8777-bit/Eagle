# Revisión de estabilidad general — 12 de diciembre de 2026

Rama: `integration/eagle-general-visual`. Esta ronda no modifica el motor de acceso ni amplía su matriz de dispositivos y versiones.

## Cambios comprobados

- La importación de videos para Custom Media rechaza dimensiones y transformaciones no finitas o fuera de rango antes de convertirlas a enteros. La prueba incluye metadatos malformados y un video real con fotograma inicial retrasado.
- La ruta de iconos por archivos comprueba todas las copias necesarias antes de escribir el primer icono de cada app. La restauración exige una copia regular y acotada, verifica los bytes escritos y trata de recuperar la imagen anterior si la escritura fue parcial. Las copias originales se conservan.
- Fuentes ignora respuestas de catálogo obsoletas, permite una sola descarga por destino y mantiene el indicador correcto cuando una URL sirve a dos destinos. Los errores se atribuyen al repositorio y recurso que iniciaron la descarga y siguen presentes.
- El diagnóstico de Prepare y el centro de compatibilidad reflejan el bloqueo real de iOS 16 no validado y del simulador. La ruta privada de laboratorio indica que solo prueba la etapa del kernel. Los gates de Prepare no cambiaron.
- Los verificadores de wallpaper admiten hasta 180 segundos para el arranque de un simulador temporal; no cambió el código de wallpapers.

## Evidencia y límites

La compilación Release para iPhone produjo un ejecutable `arm64e`. Las pruebas enfocadas de Iconos, Fuentes, Custom Media y compatibilidad pasaron. La suite general ejecutó 282 verificadores: 270 pasaron en el primer recorrido; diez verificadores históricos de proyección pasaron al repetirlos tras actualizar su contrato, y las dos pruebas de wallpaper se repitieron por tiempos de espera del simulador. Builder pasó en el segundo intento; Sharing pasó con el nuevo tiempo de arranque. El cambio final de atribución de errores de Fuentes se validó con sus pruebas enfocadas y otra compilación Release. El preflight posterior de Iconos pasó 18 casos de copia/restauración y 13 escenarios de flujo, incluido cero escrituras si falla una copia.

La compilación, las pruebas de Swift y el simulador no demuestran resultados en SpringBoard ni en el teclado bloqueado. Hay que comprobar por separado aplicar, leer el efecto y restaurar en cada modelo y versión física, especialmente iOS 26.0.

## Límite de las copias antiguas

La ruta heredada `IconThemeManager.applyThemes()` exige ahora copias verificadas antes de aplicar por archivos. La pantalla DarkBoard actual utiliza `applyLiveIcons()` y no llama esa ruta. Una copia perdida por una versión anterior no puede reconstruirse a partir de un icono ya modificado; el preflight protege cambios futuros, no convierte una copia histórica alterada en un original de fábrica.
