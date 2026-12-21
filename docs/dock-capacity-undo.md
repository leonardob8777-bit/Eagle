# Capacidad ampliada del Dock y Deshacer

El selector de Dock guarda una **elección**. Ese valor no es una lectura del
Dock visible. Una llamada aceptada por SpringBoard tampoco demuestra en todas
las versiones que la cantidad se vea aplicada: la ruta nativa puede invocar
un setter sin disponer de un getter equivalente para confirmarlo.

Para evitar que una Scene o un Estilo restaure por error la elección previa de
4 a 6 iconos después de pedir 7 a 50, Eagle guarda
`eagle.dock.extendedRequestMayBeActive` antes de iniciar la llamada nativa. El
marcador permanece ante un error o tiempo de espera, porque la llamada pudo
haber producido un efecto parcial. Mientras esté activo:

- Scene y Estilo no cambian la capacidad del Dock; informan el fallo de ese
  componente. La operación de iconos se evalúa por separado y solo continúa
  cuando su propia reserva de sesión lo permite.
- Los snapshots de Deshacer omiten la capacidad de Dock desconocida.
- El usuario puede aplicar una opción de 4 a 6 desde Dock para retirar el
  marcador después de que la llamada termine con la sesión sana.

El marcador puede permanecer tras un respring; se conserva por prudencia
hasta una aplicación estándar confirmada por la llamada. La capacidad ampliada
se vuelve a aplicar manualmente desde Dock. Esta protección no equivale a
leer la capacidad real ni a probar su apariencia en un dispositivo.

En iPad, aplicar cuatro iconos se presenta como tal, sin llamarlo restauración
del Dock estándar. El Dock de iPad puede incluir favoritos, sugerencias y
App Library, como muestra la [guía de Apple](https://support.apple.com/en-sa/guide/ipad/ipad619935ea/ipados).
