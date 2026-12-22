# Island de Aura Studio: contorno y grosor

Paquete de prueba: Eagle 1.0.8 (108). El formato de traslado no cambia;
Eagle Transfer 1.0.8 (107) sigue siendo el exportador correspondiente.

La vista previa usa el contorno principal de Starlight como referencia:
920 × 286 píxeles dentro del arte transparente de 1200 × 500 de Island
Gallery. Parte del stage completo de Gallery (210 × 68 puntos y escala 1,40)
y deja 32 puntos para la luz exterior en ventanas estrechas. El objetivo del
contorno es 225,4 × 70,07 puntos; el tamaño anterior era 190 × 55.

Gallery conserva su fórmula de ancho y su escala. Aura comparte esas medidas
de referencia, sin reducirlas de nuevo por los márgenes de su tarjeta. Los
estilos fotográficos también conservan la proporción del arte. El contorno
nítido de la vista previa pasa de 4 a 8 puntos, con halo de 16 y blur de 12.

## Efecto aplicado

- La superficie adaptativa usa borde de 8 puntos y radio de halo de 38,
  frente a 5,6 y 32. Se conservan sus límites, posición y adaptación a las
  actividades de iOS.
- La decoración compacta propia de Eagle para Glow, Pulse, Tint y Rainbow
  pasa de 134 × 39 a 140 × 42 puntos, manteniendo su centro, con borde 8 y
  halo 38. No se modifica la vista de contenido de Apple.
- Photo y Gallery conservan su calibración nativa. Los distintos PNG tienen
  márgenes y luces diferentes: el lienzo completo no equivale a la cápsula.
- Dock, los colores elegidos, la posición, las animaciones y el recorrido de
  Restore conservan sus implementaciones anteriores.

Las capturas de simulador pueden comparar la vista previa. Las pruebas de
geometría y CALayer validan parámetros y que no se redimensione el contenido
adaptativo. El ancho visible aplicado y la expansión con música o
temporizadores requieren una prueba física de Apply y Restore.

Esta modificación nativa se limita a parámetros de dibujo y al rectángulo de
la decoración propia en dos funciones de pe/rc.m. No cambia el acceso,
Prepare, PAC, EXC_GUARD ni la limpieza de sesiones.
