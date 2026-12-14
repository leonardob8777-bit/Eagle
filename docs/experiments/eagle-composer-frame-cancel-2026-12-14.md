# Cancelación de fotogramas en Composer

Rama aislada `experiment/eagle-composer-frame-cancel-2026-12-14`, basada en
`eb376549` después de integrar la poda de Composer y la publicación acotada
de Custom Media. Este corte modifica solamente la extracción de fotogramas para
analizar un video elegido en Composer; no cambia Prepare, Apply, Restore ni
las matrices de compatibilidad.

Antes, Composer esperaba siete callbacks de `AVAssetImageGenerator` sin
conectar la cancelación de la tarea. Al cerrar o cambiar la selección, el
generador podía continuar trabajando y la continuación permanecía pendiente
hasta recibir todos los callbacks. Apple documenta que
[`cancelAllCGImageGeneration()`](https://developer.apple.com/documentation/avfoundation/avassetimagegenerator/cancelallcgimagegeneration%28%29)
envía callbacks con resultado cancelado para solicitudes pendientes. Por eso
no basta cancelar el generador y seguir contando resultados: la continuación
necesita un dueño que la resuelva una sola vez.

`EagleComposerFrameBatch` guarda la continuación, el conjunto de tiempos
solicitados y los fotogramas recibidos bajo un bloqueo. La cancelación toma la
continuación una sola vez, detiene el generador y descarta callbacks tardíos
o repetidos. Un segundo bloqueo ordena la publicación de solicitudes frente
a la cancelación, incluso si esta llega antes de iniciar el generador. Los
tiempos cuantizados repetidos en videos muy cortos se solicitan una sola vez.
Cuando llegan todas las respuestas, la puntuación visual se calcula fuera
del bloqueo y la tarea comprueba cancelación entre fotogramas. Se conserva la
prioridad del fotograma con mayor puntuación y la selección fotográfica no
cambia.

El callback de AVFoundation captura débilmente el lote. Así el generador,
retenido por el cierre de cancelación del lote, no forma un ciclo de retención
con su propio callback. La tarea mantiene el lote durante la espera; después
de completar o cancelar, el generador puede conservar el callback sin dejar
vivo el lote.

`verify_eagle_composer_frame_batch.py` compila y ejecuta el estado real con
callbacks fuera de orden, duplicados, desconocidos y tardíos; cancelación
antes y durante el trabajo; todas las respuestas fallidas; y 64 carreras
entre el último callback y cancelación. Un generador simulado retiene el
callback después de completar o cancelar y comprueba que el lote se libera.
El verificador de importación de
videos también comprueba el código real de Composer para iOS 16 con
aislamiento de actor y advertencias como errores. No se ha ejecutado
PhotosPicker ni esta extracción en un iPhone físico. El fixture de estado
no prueba la conducta interna de AVFoundation en cada build de iOS.
