# Límite de espera al extraer un fotograma en Composer

Rama aislada `experiment/eagle-composer-frame-timeout-2026-12-14`, basada en
`75e32de9`. Este cambio solo afecta la extracción de fotogramas de un video
seleccionado en Composer. No cambia Prepare, Apply, Restore ni las puertas de
compatibilidad.

El lote de Composer espera una respuesta por cada tiempo solicitado. Si
AVFoundation omite una respuesta y la selección sigue activa, la continuación
no terminaba. Ahora, una vez enviada la solicitud, se arma un límite de 90
segundos. Al vencer, se cancela la generación y se termina la continuación
exactamente una vez. Si ya hay fotogramas válidos se analiza el mejor entre
ellos; si no hay ninguno se informa el error existente de extracción. Un
callback tardío no cambia el resultado. La cancelación del usuario conserva
su prioridad y sigue arrojando `CancellationError`.

El temporizador no retiene el lote ni el generador. Se cancela al terminar
normalmente o al cancelar la importación, para evitar tareas dormidas durante
el resto de los 90 segundos. El fixture ejercita silencio total, respuesta
parcial, 64 carreras entre callback y plazo, cancelación y liberación con un
generador que conserva el callback. La prueba de importación comprueba el
código real con el SDK de iOS 16 y concurrencia estricta.

El plazo es una red de seguridad, no una medición de rendimiento por modelo.
No acota la carga asíncrona de duración previa a la solicitud. Quedan por
probar PhotosPicker, AVFoundation y la extracción en un iPhone físico, con
videos cortos y grandes y cancelación al cambiar de selección.
