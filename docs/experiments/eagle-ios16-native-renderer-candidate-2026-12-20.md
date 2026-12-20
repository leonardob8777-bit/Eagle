# Candidato de renderer nativo para iOS 16

## Alcance y evidencia

Esta rama prepara intentos separados de Island y Dock en iOS 16 después de
Prepare. La compatibilidad de Prepare en 16.x continúa siendo experimental.
La ruta de Island se limita al iPhone 14 Pro (`iPhone15,2`) y 14 Pro Max
(`iPhone15,3`), los modelos con Dynamic Island que pueden ejecutar iOS 16.
Dock se limita a iPhone: el Dock flotante de iPad requiere otro host.

La presencia de clases privadas en headers públicos de investigación no
demuestra que Eagle pueda aplicar un efecto visible. Este Mac no dispone de
runtime de SpringBoard iOS 16 ni de una prueba física de Apply y Restore.
Una compilación y las pruebas de contrato solo acreditan el código candidato.

## Contrato de seguridad

Island exige una ventana visible de clase `SBSystemApertureWindow`, límites
plausibles y una sesión RemoteCall sana con hilo aislado. Los accesos a UIKit
se hacen en el hilo principal mediante `NSInvocation`, que conserva el ABI
real de parámetros escalares y estructuras. Un host ausente termina antes de
escribir. Tint queda cerrado mientras no exista un destino nativo comprobado
para su fondo adaptable en iOS 16. El color RGB solicitado se aproxima a una
paleta UIKit de colores nombrados, porque la llamada remota de cuatro valores
`CGFloat` todavía no tiene recibo en SpringBoard iOS 16; la previsualización
puede diferir del resultado. La misma sustitución se aplica a los fotogramas
de color de Rainbow; las fotos y videos conservan sus recursos visuales.

El overlay de Island usa etiquetas de Eagle y conserva el anterior mientras
prepara el siguiente. Rechaza etiquetas de staging/rollback ambiguas antes
de aplicar. Restore retira únicamente los elementos propios de Eagle y
requiere lectura posterior; un resultado positivo no prueba efecto visual.

Dock exige por separado una vista `SBDockView` ligada a una ventana, con
dimensiones plausibles y perteneciente a `SBRootFolderView`. La ventana Home
puede estar oculta mientras Eagle ocupa la pantalla; esto no bloquea Restore.
Una cadena de controladores que no entregue esa vista
exacta es una ausencia de capacidad, no una invitación a pintar otra vista.
La transacción prepara dos hijos propios, relee su pertenencia y etiquetas,
conserva los anteriores y solo los sustituye tras la comprobación. Restore
busca todas las etiquetas Eagle, incluso duplicados de una operación
interrumpida, sin reinicializar capas stock del Dock. Un fallo o rollback
incierto debe retirar el estado local de éxito y bloquear nuevos intentos
hasta recuperar la sesión.

Las rutas existentes de iOS 17/18 y el candidato de iOS 26 mantienen sus
propios descubridores. Battery Aura no entra en la ampliación de iOS 16.
Custom Media y Scenes usan el renderer de su superficie: importar o
previsualizar por sí solo no significa Apply en SpringBoard.

## Comprobación de código

La compilación Release para iPhoneOS sin firma produce un ejecutable
`arm64e`. El contrato nativo iOS 16 pasa y rechaza 23 mutaciones de seguridad,
incluidas las puertas de hardware, host, lectura, Restore, batería y paleta
animada. Los contratos nativos iOS 26 de host, staging y Restore siguen
pasando. La suite general obtuvo 426/432 en la primera pasada; los seis
fallos eran fixtures con la firma anterior y frases nuevas sin traducción.
Después de corregirlos, el reintento formal pasó 6/6. La suite excluye ocho
verificadores que requieren artefactos o simuladores específicos; esas
exclusiones son anteriores a esta rama.

## Prueba física pendiente

Para cada tester: registrar modelo exacto, versión y build de iOS, build de
Eagle, Prepare, efecto elegido y resultados separados de Apply, lectura
nativa, aspecto visible, cambio de app, Restore y cualquier reinicio. En
Island, empezar con Glow estático y luego probar foto y video; en Dock,
empezar con estilo estático y luego medio personalizado. Si falta el host,
guardar el reporte de Compatibilidad sin reintentar a ciegas. La prueba
debe confirmar también que el tema previo sobrevive a un Apply rechazado y
que Restore no modifica las vistas stock.

Hasta tener esos resultados, el estado correcto es **candidato experimental
con efecto físico no verificado**. No corresponde marcar iOS 16 como
compatibilidad plena ni publicar un IPA basado solo en estas pruebas.
