# Eagle: diseño vectorial original de Aura Studio

Desde la build 112, el estilo Eagle se dibuja con colores y geometría nativos.
No utiliza PNG, vídeo, sprite sheet ni una secuencia de imágenes. Los 48 PNG
y su generador de la build 111 se retiraron; el commit `3f582ff8` conserva
esa implementación histórica.

La cápsula, el trazo discontinuo blanco/plata y el relleno gris se calculan
con UIBezierPath, CAShapeLayer y Core Animation. No hay logotipo, silueta de
águila, tipografía ni imagen importada. El vídeo del usuario se usó como
referencia de movimiento, sin incorporar sus píxeles o sus recursos.

La vista previa y el efecto aplicado comparten ciclo de 2,4 segundos,
patrón [60, 92], fase 0 a −152 y grosor de 3 puntos. Los colores se interpolan
como CGColor en las capas; la fase se mueve de forma continua.

Consulta [aura-eagle-native-colors.md](aura-eagle-native-colors.md) para el
contrato de dibujo, propiedad de recursos, recuperación y límites de prueba.
