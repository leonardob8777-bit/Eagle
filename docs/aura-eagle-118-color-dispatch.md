# Aura Studio Eagle: corrección de colores UIKit, build 118

## Fallo observado

El iPhone 16 Pro (`iPhone17,1`) con iOS 18.6.2 (`22G100`) tenía instalada
Eagle 1.0.8 (117). En el intento registrado el 26 de diciembre de 2026,
Restore de Isla terminó correctamente y la petición siguiente seleccionó
Eagle (`mode=37`). La búsqueda del host y la geometría de 134 × 44 terminaron
bien. La operación se detuvo al configurar el estilo, antes de adjuntar el
dibujo, con resultado `-11` y una llamada no verificada.

La pila señala la primera consulta de `UIColor.blackColor` en la rama propia
de Eagle. Esa consulta utilizaba un mensaje escalar, mientras el renderer
común consulta UIKit por su ruta de UI existente. El registro indica
`budgetExceeded=0`: aumentar el presupuesto no resolvería el fallo observado.
La captura del usuario confirma el aviso de verificación fallida y el bloqueo
de la sesión. El registro no demuestra que SpringBoard se reiniciara.

## Cambio

La corrección usa la ruta de UI existente para resolver la paleta de Eagle y
conserva sus objetos durante la operación. El dibujo, el arranque de la
animación y su verificación reutilizan esa paleta. La geometría, los colores,
el trazo y las comprobaciones de restauración conservan su diseño.

El identificador del renderer en los informes cambia a
`2026.12.26-eagle-vector-ui-palette`, y la compilación de prueba es 118.
La base incluye los cambios visuales de 117 y la integración Terminus que
quedó en pausa; este trabajo se limita al tema Eagle y su aviso de error.
El aviso EN/ES es breve para que el banner muestre el acceso a Diagnóstico
y la instrucción de cierre completo. El motivo técnico y el detalle adicional
se conservan completos en el informe.

## Alcance de la validación

La prueba UIKit local de la versión anterior pasa, pero ejecuta sus llamadas
en un único proceso sobre el hilo principal. Por ello no distingue la ruta
escalar del despacho de UI que se usan en el dispositivo.

La nueva prueba local pasa con el header de producción: resuelve la paleta
por UI una sola vez, conserva los cinco propietarios tras drenar el
autorelease pool y comprueba su liberación completa y parcial. Volver el
getter a la ruta escalar hace fallar la prueba. La paleta usa 15 llamadas
normales antes de la reserva crítica; el dibujo conserva 14 llamadas
críticas (4 de staging, 7 de arranque y 3 de verificación), sin cambiar sus
límites. También pasan los 15.048 casos de geometría y las comprobaciones
locales de restauración y animación.

Release arm64e de Eagle 1.0.8 (118) compila. El empaquetado verifica identidad
`app.eagle.personalization`, integridad ZIP, firma ad hoc de los ejecutables
y los 20 archivos de licencia/atribución del bundle. El paquete conserva la
versión visual existente y Terminus en su alcance previo.

La corrección necesita confirmación física de Apply y Restore en el iPhone.
Una compilación o una prueba de Simulator no acreditan ese resultado.
