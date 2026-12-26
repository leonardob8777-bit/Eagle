# Aura Studio 1.0.8 (121): contorno de puntos y Dock sin Pulse

Base: `6616ef0d`, build 120. El usuario confirmó que los efectos se
aplicaron y pidió estos dos cambios de apariencia/selección.

## Eagle

La cápsula blanca de 134 × 44 puntos y su sombra negra permanecen iguales.
El segmento negro largo se sustituye por 48 puntos circulares de 1,5 puntos
de diámetro, distribuidos uniformemente en todo el perímetro. Las imágenes
de preview y aplicación se obtienen del mismo generador local.

Se conservan 48 fotogramas de 402 × 132 píxeles, 20 fps y duración de
2,4 segundos. Durante un ciclo el patrón avanza una distancia entre puntos,
cerrando sin salto. Avanzar todo el perímetro en esos mismos fotogramas
produciría aliasing en un patrón repetido; se utiliza el desplazamiento
corto para que el movimiento se vea continuo. El consumo decodificado de
la caché sigue siendo 10.188.288 bytes.

No cambia el installer nativo, el transporte ni los límites de llamadas.
La ruta de imágenes y Core Animation es la misma que se aplicó en 120.

## Dock

Pulse deja de ofrecerse o seleccionarse en Aura Studio. Un borrador antiguo
de Dock con modo 2 pasa a Glow. Se conserva el identificador histórico 2 y
el perfil activo anterior para que Restore pueda retirarlo correctamente;
la migración del borrador no modifica el efecto activo ni sus recibos.
La migración histórica de Pulse de Island a Eagle se conserva.

## Batería

El usuario pidió evaluar también diseños propios del icono de batería.
La implementación oculta BatteryAuraView solo acepta RGB y estilo
Fill/Full/Neon para el icono original en iOS 17/18. Utiliza un flujo antiguo
de sesiones y su Restore cuenta vistas procesadas sin verificar los colores
originales. No admite imágenes o formas de icono personalizadas. Por tanto,
no se reactiva ese módulo en 121 ni se presenta el reemplazo como validado.
Tampoco se modifica la capacidad física o salud real de la batería.

## Validación

El fixture UIKit comprueba en los 48 fotogramas: 48 componentes negros
circulares separados, cobertura de los cuatro tramos, espaciado uniforme,
avance entre fotogramas y cierre del bucle. Conserva las pruebas de
presentación animada, cuerpo blanco, Reduce Motion, retenciones y rechazo
de fallos de transferencia/configuración.

Pasan en Debug y Release las comprobaciones de metadata, políticas,
borradores y perfiles. La prueba integrada confirma que Pulse no puede
seleccionarse, la migración es idempotente, los perfiles activos se
conservan y Restore sigue enviando modo 0.

Release arm64e de Eagle 1.0.8 (121) compila. El empaquetado verifica firma
ad hoc, integridad ZIP y los 20 archivos exactos de licencia/créditos. Se
comprobaron identidad, build y el tag
`2026.12.26-eagle-dotted-orbit` en el ejecutable del IPA final.

Artefacto: `build/Eagle-1.0.8-121-Aura-Dotted-Orbit.ipa`.
SHA-256: `203085d87d06815cbb6d8f92771263f8469f0d56ef0651ef8ba8a8ab9ce272bc`.

La apariencia de 121 todavía necesita la revisión visual del usuario en
el iPhone. La aplicación de 120 fue confirmada por el usuario.
