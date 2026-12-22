# Island de Aura Studio: forma aplicada

Candidato: Eagle 1.0.8 (109). El formato de traslado no cambia; Eagle Transfer 1.0.8 (107)
sigue siendo el exportador correspondiente.

## Corrección respecto de la build 108

El usuario pidió ensanchar y engrosar la forma aplicada en el teléfono. La
build 108 amplió la vista previa y reforzó el borde y el halo, pero mantuvo
la forma nativa en su ruta adaptativa. Su decoración compacta era de
140 × 42 puntos. Eso no resolvió el cambio de forma solicitado.

La captura `IMG_5882.jpg`, de 1206 × 260 píxeles, muestra una cápsula violeta
saturada de 420 × 126 píxeles: aproximadamente 140 × 42 puntos si la captura
tiene escala 3×. Es una medición de la imagen comunicada por el usuario, no
una identificación del dispositivo ni una lectura de la jerarquía en vivo.

La vista previa de 108, con referencia de 225,4 × 70,07 puntos, se conserva
como presentación. Cambiar esa vista previa no constituye la corrección de
geometría aplicada de 109 ni demuestra el resultado en el teléfono.

## Objetivo de geometría real

El cuerpo principal de Starlight ocupa aproximadamente 920 × 286 píxeles en
su PNG transparente de 1200 × 500. La nueva decoración propia de Aura toma
esa proporción, con un ancho aplicado objetivo de 174 puntos:

`alto = 174 × 286 / 920 ≈ 54,09 puntos`

La cápsula objetivo es, por tanto, **174 × 54,09 puntos**, con radio de esquina
de aproximadamente 27,05 puntos y el centro anterior conservado. Frente a
140 × 42 representa aproximadamente un 24 % más de ancho y un 29 % más de
alto. Una captura equivalente a 3× permitiría contrastar aproximadamente
522 × 162 píxeles, excluyendo el halo.

Glow, Pulse y Rainbow usan un `UIView` decorativo real de Eagle detrás del
contenido nativo, con `zPosition = -1`, interacción desactivada y
autoresizing para acompañar los cambios del host. La decoración tiene sus
propias dimensiones; no redimensiona el contenido de Apple ni sustituye sus
controles de música o temporizadores.

El modo 3 (Tint), no expuesto en la selección actual, mantiene su ruta
anterior y no forma parte de esta corrección. Los PNG de Photo y Gallery
conservan sus márgenes, su lienzo nativo de 174 × 67 y su calibración. Ese
lienzo transparente no equivale a una cápsula opaca de 174 × 67: las estrellas,
el halo y el cuerpo principal ocupan regiones distintas.

## Verificación local y prueba física pendiente

El fixture UIKit de Simulator comprueba píxeles reales fuera de los límites
nativos, contenido por encima de la decoración, ausencia del contorno nativo
duplicado, expansión/contracción y retirada sin alterar el contenido. Ejecuta
6.355 casos de la función de geometría exacta de producción. El verificador
de dibujo añade 15.048 casos y conserva los parámetros y animaciones de
Gallery, Restore y los offsets existentes. Los contratos nativos de iOS 16
y 26 y las comprobaciones de preview, colores, integración y mensajes de
Aura también pasan. El contenido de Apple no recibe frame, bounds ni transform
nuevos.

La build Release arm64e 109 compila. El IPA pasa integridad ZIP y firma
ad hoc; sus 49 secciones Mach-O con datos coinciden con el ejecutable recién
compilado. Esto verifica el paquete, no instalación ni ejecución física.

El cambio Aura → Gallery conserva el padre y el orden originales del Aura
anterior cuando se rechaza la candidata. La identificación del fondo nativo
admite el único hijo decorativo verificado de Eagle para permitir Apply y
Restore sucesivos; no admite vistas arbitrarias con contenido.
El fixture ejecuta el helper de rollback de producción con adaptadores
locales de UIKit: cubre padre anidado intacto o separado, Gallery directo,
rechazo de padre externo y ausencia de predecesor. También comprueba que
`hitTest` sigue llegando al contenido nativo. No ejecuta transporte remoto.

Estas comprobaciones no acreditan el efecto físico. El tester debe comprobar
Apply y Restore, medir la forma visible y abrir una Live Activity de música
o temporizador para confirmar que el contenido y los controles siguen
visibles y utilizables. No se declara validada físicamente la build 109.
Instalar otra build no redibuja por sí solo el Aura que ya sigue en
SpringBoard: hay que usar Restore y aplicar de nuevo. El objetivo compacto
de 174 × 54,09 corresponde al ancla de 134 × 39; el host adaptativo conserva
sus insets al expandirse. Los ancestros de iOS pueden imponer recortes que
este fixture aislado no reproduce.

El cambio se limita al dibujo de Island y su composición visual. No cambia
el acceso, Prepare, PAC, EXC_GUARD ni la limpieza de sesiones.
