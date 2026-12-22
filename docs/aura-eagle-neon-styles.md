# Aura Studio: Glow relleno y Eagle neón

> Registro histórico de 111. La build 112 sustituye los fotogramas por
> [colores y trazo vectorial nativos](aura-eagle-native-colors.md).

Candidato de prueba: Eagle 1.0.8 (111), sobre la geometría aprobada en 110.

## Identidad y comportamiento

Se conserva Aura Studio: distribución, tipografía, controles, cápsula, halo,
posiciones y mecanismo de Restore. No se incorpora un logotipo al nuevo
estilo. El objetivo compacto sigue siendo 134 × 44 puntos; la función de
geometría no cambia.

- **Glow / Brillo** conserva su nombre y usa el color elegido como relleno
  opaco de toda la cápsula. El fondo del dibujo propio y el fondo nativo
  reciben el mismo color. Antes de confirmar el dibujo se comprueba que el
  fondo de la vista propia coincide con ese color.
- **Eagle** sustituye a Pulse en el selector de Island. Dos destellos de
  neón blanco con estelas recorren el perímetro, sobre un cuerpo relleno en
  gris y negro. No emplea cambio de matiz ni un logotipo.
- **Rainbow** mantiene su animación y presentación anteriores.

Los recortes físicos de la cámara no se modifican. Las vistas previas de
Glow y Eagle no añaden agujeros negros ficticios al relleno.

## Modos y datos existentes

Eagle utiliza el valor nuevo `37`; Glow sigue en `1`. El valor `2` de Pulse
permanece válido para Dock, perfiles activos anteriores y Scenes guardadas.
Al abrir el editor se cambia únicamente el borrador Island de Pulse a Eagle;
el estado aplicado no cambia hasta un Apply correcto. El nuevo editor de
Scenes también ofrece Eagle para Island. La ejecución de Scenes históricas
con Pulse conserva su comportamiento.

Eagle no se clasifica como textura fotográfica de Gallery. Usa el tamaño
aprobado de Aura, sin heredar el lienzo transparente de 174 × 67 de Gallery.

## Recursos y movimiento

La secuencia original tiene 48 PNG de 402 × 132 píxeles, a escala 3×. El
póster es `EagleAuraSignature`; siguen `EagleAuraSignature01` a `47`.
La generación reproducible y la procedencia se documentan en
[eagle-aura-signature-artwork.md](eagle-aura-signature-artwork.md).

Se reutiliza la transferencia de UIImage/CGImage y la animación de
`CALayer.contents` empleadas por Gallery Live. El ciclo dura 1,6 segundos,
con 30 fotogramas por segundo. El tamaño de píxeles decodificados es
10.188.288 bytes por secuencia; esta cifra no incluye cachés de UIKit,
metadatos ni copias transitorias. No se añaden reproductores ni timers a
SpringBoard, ni se amplían los presupuestos de llamadas o sus timeouts.

El póster se instala durante staging. La animación se añade cuando el dibujo
ya está en una ventana; deben verificarse sus 48 imágenes, duración y
repeticiones antes de promoverlo. Si falla, se restaura el dibujo anterior.
Con Reducir movimiento se usa el póster. La vista previa usa la misma
secuencia y pausa su Timeline al desaparecer o quedar inactiva la escena.

## Validación y límites

Las comprobaciones locales cubren políticas, migración del borrador,
perfiles activos, colores, recursos, nombres de frames, fases del bucle,
accesibilidad, operaciones y feedback. El fixture UIKit ejecuta los helpers
de dibujo con adaptadores locales; esto no ejecuta el motor de acceso.

Resultados locales de 111:

- Doce gates de UI/Core, más los tres de estado de perfiles, presentación
  de perfiles y contrato de ejecución, pasan en sus configuraciones de
  compilación correspondientes.
- Pasan 15.048 casos de geometría y los contratos nativos de iOS 16/26.
- El fixture nativo ejecuta los helpers reales: cinco colores Glow y 45
  píxeles interiores opacos, 48 CGImages distintos y avance visible de
  `presentationLayer` tras 80 ms; también comprueba Reducir movimiento y
  rechazos de recursos/canales/setters inválidos.
- Pasan los recursos, la continuidad del bucle y la cobertura de texto
  activo en chino, ruso y vietnamita.
- Release arm64e compila. El IPA verifica ZIP, identidad y firma ad hoc;
  sus 49 secciones Mach-O con datos y `Assets.car` coinciden con el producto
  recién compilado. Los 48 frames constan en el catálogo compilado a 3×.

La función de tamaño, el helper de rollback y el helper de Restore son
idénticos a 110. El código nativo fuera del dibujo de Island y la admisión
explícita del modo 37 no cambia.

La nueva build necesita comprobación física de Glow, Eagle y Restore, además
de música o temporizadores. No se declara medido el consumo real de memoria,
batería ni la fluidez en cada versión o modelo. El acceso, Prepare, PAC,
EXC_GUARD y las compatibilidades del motor permanecen fuera de este cambio.
