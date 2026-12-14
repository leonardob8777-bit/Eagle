# Cancelación temprana de descargas acotadas

`EagleBoundedDownloadedData` ya limitaba la memoria al abrir el archivo
descargado, pero `URLSession.download(for:)` podía transferir una respuesta
completa y ocupar almacenamiento temporal antes de comprobar el límite.
El lector compartido ahora crea una tarea de descarga en `URLSession.shared`,
le asigna un delegado propio antes de iniciarla y la cancela cuando la longitud
anunciada o los bytes escritos superan el máximo del consumidor. Conserva la
sesión compartida, las peticiones GET/POST y los límites existentes de cada
catálogo o paquete.

El callback de descarga abre el archivo temporal y entrega solo su descriptor.
La lectura acotada ocurre después del callback, cuando ya no bloquea la cola
del delegado, y siempre cierra el descriptor. Una continuación protegida por
lock se resuelve una sola vez ante éxito, error o cancelación; la cancelación
del trabajo que espera también cancela su tarea de red.

`verify_bounded_download_lifecycle.py` usa un servidor local que envía una
respuesta pequeña, una respuesta grande con longitud anunciada y otra por
chunks. Comprueba GET y POST, que el servidor no complete las respuestas
grandes antes del corte, y cancelaciones activas e inmediatas. Los verificadores
de catálogos y Passcode ejercitan el mismo lector con consumidores reales.

El callback llega después de que URLSession haya escrito algún bloque, y la
red puede tener bytes en tránsito: el límite no es una reserva exacta de disco.
Las pruebas locales y el build no demuestran comportamiento de una red móvil ni
de todos los servidores; conservar el rechazo por tamaño al leer el descriptor
protege también si el callback llegó tarde.
