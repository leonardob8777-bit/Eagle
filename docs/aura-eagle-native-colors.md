# Eagle: colores y trazo nativos en Aura Studio

> Registro histórico de las builds 112–119. Tras el fallo físico localizado
> en `setPath:` y el nuevo diseño solicitado, la ruta de 120 se describe en
> [Eagle blanco y Dock completo](aura-eagle-120-white-orbit-dock.md).

Candidato: Eagle 1.0.8 (112). Sustituye el método de fotogramas de 111 para
el estilo Eagle. El usuario pidió expresamente colores directos, sin vídeo
ni PNG, conservando la identidad de Aura Studio.

## Apariencia

Eagle mantiene el modo 37 y la cápsula compacta de 134 × 44 puntos. El cuerpo
permanece relleno: oscila suavemente entre gris oscuro y gris medio. Un
trazo blanco y plata recorre el contorno sobre una base negra, inspirado en
el movimiento segmentado de la referencia de vídeo; no copia sus píxeles,
sus colores ni un logotipo.

Se mantienen el layout, tipografía, controles, halo y posiciones de Aura
Studio. Glow conserva el relleno opaco implementado en 111. Rainbow mantiene
su comportamiento. Perfiles, Scenes, valores guardados y política del modo
37 no cambian.

## Dibujo real

El UIView propio de Eagle contiene un único CAShapeLayer:

- Trazo de 3 puntos, extremos redondos y patrón `[60, 92]`.
- CABasicAnimation mueve `lineDashPhase` de 0 a −152 en 2,4 segundos,
  con velocidad lineal y repetición.
- CAKeyframeAnimation interpola **CGColor** directamente: el fondo cambia
  de gris oscuro a gris y vuelve; el trazo cambia de blanco a plata y vuelve.
- No se anima `contents`, no se crea CGImage y no hay reproductor de vídeo.

El contorno es un UIBezierPath de geometría vectorial. Un archivo seguro de
NSSecureCoding, generado localmente y limitado a 16 KiB, transporta sus
comandos geométricos; el decodificador admite únicamente UIBezierPath.
No transporta imágenes ni fotogramas. El decoder es propiedad de la operación
hasta que CAShapeLayer copia el CGPath. La prueba de roundtrip permite el
redondeo Float32 del archivo, sin exigir igualdad binaria de paths.

Los 48 imagesets y su generador de 111 se retiran. Permanecen recuperables
en el commit `3f582ff8`. Los recursos multimedia de otros módulos no cambian.

## Tamaño, movimiento y recuperación

La vista de Eagle conserva 134 × 44 al expandirse el contenedor de una
actividad. Sus márgenes flexibles la mantienen centrada; no se estira el
path ni se modifica el frame o transform de Apple. El contenido nativo
sigue por encima y Eagle no recibe toques. Este estilo compacto no pretende
envolver todo el panel expandido de una actividad.

La vista previa también usa formas vectoriales y una fase continua, sin
selección de fotogramas. Se pausa al desaparecer o quedar inactiva la
escena. Reducir movimiento conserva la fase estática, tanto en preview
como al aplicar.

La estructura, path, patrón, colores y claves de animación se comprueban
antes de promover el dibujo. Un elemento incompleto no se promueve; se
conservan la transacción de compensación y el Restore por tags existentes.
No se reactivan los renderers espaciales antiguos,
ni se amplían presupuestos o timeouts del motor.

## Límites de validación

Los fixtures ejecutan los helpers de producción con adaptadores locales de
UIKit/Core Animation, incluyendo la transferencia segura del path, movimiento
de la fase y cambios reales de color en presentationLayer. Eso acredita el
dibujo local y sus condiciones de fallo; no ejecuta el transporte de acceso
ni demuestra el resultado físico en SpringBoard.

Resultados locales de 112:

- Doce gates de UI/Core pasan; los de estado de perfiles y contrato de
  ejecución también pasan. Se comprueban 4.920 fases continuas y límites
  numéricos, sin cuantización por fotogramas.
- Pasan 15.048 casos de geometría y los contratos de dibujo iOS 16/26.
- El fixture UIKit ejecuta el header y el estilo común de producción:
  5.896 muestras de path, colores y fase visibles en presentationLayer,
  Reducir movimiento y fallos de clase, transferencia o setters.
- El efecto usa 4 llamadas main en staging, 7 al arrancar y 3 en la
  comprobación posterior: 14 dentro de su integración, sin aumentar límites.
- Release arm64e compila. El IPA verifica identidad, ZIP y firma ad hoc;
  sus 49 secciones Mach-O con datos y Assets.car coinciden con el producto
  recién compilado. El catálogo compilado contiene **cero** recursos de
  imágenes del anterior Eagle.

Tras instalar 112 hay que usar **Restore → Apply**: el efecto de 111 que
permanezca en SpringBoard no se convierte automáticamente. Queda por probar
la aplicación y restauración de esta build en el dispositivo, además de
música, temporizadores y consumo real. No cambia Prepare, PAC, EXC_GUARD
ni el rango de compatibilidad del motor.
