# Captura de kernelcache ligada al motor seleccionado

Fecha: 14 de diciembre de 2026. Rama de integración:
`integration/eagle-stability-2026-12-13`.

`EaglePrepareEngine` ofrece ahora una capacidad opcional
`EagleKernelCacheCaptureAccess`. Solo `EagleDarkSwordPrepareEngine` la implementa.
`EagleAccessManager` la expone cuando el Prepare seleccionado está listo; los
tres puntos de uso capturan esa capacidad antes de enviar trabajo al hilo de
fondo. `fetchkcache(capture:reservation:)` comprueba que el llamador posee la
reserva compartida y rechaza una capacidad ausente o una reserva terminada.
Un motor futuro que no implemente captura no entra por accidente en DarkSword.

La implementación DarkSword conserva las comprobaciones de disponibilidad del
exploit, self proc/task y los siete offsets, además de la redirección vnode,
lectura acotada a 1 GiB, publicación y limpieza del backup en el mismo orden.
La reserva sigue cubriendo la captura y `dlkcache()`, y las descargas manuales
siguen informando cuando otra operación ocupa el acceso compartido.

El fixture `verify_kernelcache_engine_capability.py` ejecuta un motor sin
capacidad, un motor no preparado, una reserva ajena/terminada y las diez
condiciones originales de entrada DarkSword. También compara el guard
trasladado con el código anterior a este corte. Pasaron los fixtures de límite
y publicación de captura, Prepare, la barrera de llamadas `ds_*`, traducciones
activas y las verificaciones del gestor. Las variantes iOS Release normal y
privada A18 compilaron sin firma con ejecutable Mach-O `arm64e`.

Esta es una separación de capacidad Swift, no una sesión nativa sustituible.
La redirección vnode y el KRW siguen siendo globales y DarkSword sigue siendo
el único motor completo registrado. Las llamadas directas `ds_*` fuera del
adaptador bajaron de 381 a 378 en 13 archivos. Ningún test local prueba una
captura física, Prepare, efectos visibles o Restore en iOS 26.
