# Aura Studio 1.0.8 (120): Eagle blanco y Dock completo

Base: `7f5c8418`, con el trabajo de interfaces y proveedores de Terminus
de `007372d0` conservado. Este cambio se limita a la apariencia y la
selección de estilos de Aura Studio.

## Evidencia y diseño solicitado

El usuario confirmó Glow y Rainbow en 118. Los registros de 118 muestran
un timeout durante el estilo Eagle. El informe de 119
`Eagle-Prepare-Diagnostic-20261226-101008.txt` lo localiza al enviar
`setPath:` a la capa vectorial: el estilo base y el decode del path ya
habían terminado. Después cambia el PID de SpringBoard y se activa el
bloqueo de seguridad. Este resultado no establece la causa interna del
fallo de Core Animation.

El nuevo diseño pedido es una cápsula blanca de 134 × 44 puntos, un
solo hilo negro recorriendo el borde y sombra negra. La vista previa y
el efecto deben utilizar los mismos fotogramas de 402 × 132 píxeles:
48 fases en 2,4 segundos, hilo de 1,5 puntos y longitud del 22 % del
perímetro. La sombra corresponde a la capa de la cápsula, con radio
14 puntos y opacidad 0,85. Los recortes físicos de cámara permanecen
negros. Reducir movimiento conserva el primer fotograma.

La animación utiliza `CAKeyframeAnimation(contents)` y el consumidor
de imágenes existente de Eagle. No asigna un path a una capa vectorial
del proceso de UI. La preparación de las imágenes ocurre antes de la
mutación de la vista; solo se publica el candidato cuando se verifica
la instalación. Un fallo debe conservar o restaurar el estilo anterior.

## Dock

La ruta anterior usa constantes distintas para el borde y el brillo,
por lo que pueden separarse del fondo real del Dock. La corrección toma
el frame y la curvatura del material original cuando puede verificarlos.
Las nuevas opciones se admiten solo con esa geometría verificada.

Los estilos nuevos son Solid (`38`), con el color elegido opaco, y
Rainbow (`39`), con fondo, borde y halo recorriendo la misma paleta de
nueve colores UIKit nombrados en 4,8 segundos. Así se conserva el método
de construcción de color que ya utiliza Dock; el nuevo estilo no vuelve
al constructor RGBA descartado en ese renderer. Son exclusivos del Dock.
Los identificadores y perfiles anteriores se conservan; el Rainbow histórico `4` continúa
siendo el estilo de Island. Elegir un color desde Rainbow del Dock pasa
a Solid, para mantener el relleno completo.

## Validación

El fixture UIKit del renderer Island activo utiliza los helpers de producción:
verifica 48 imágenes únicas, 10.188.288 bytes decodificados, interior blanco,
movimiento del hilo en ambos ejes y avance real de `presentationLayer.contents`.
Comprueba Reduce Motion, retenciones, lectura del poster y rechazo de
transferencias, `setValues:`, `setCalculationMode:` y duración fallidos.
Pasan los 15.048 casos de geometría de Island.

El recuento por inspección del installer de Island, con el host resuelto por
sus entradas actuales, llega a 60/64 llamadas críticas en el caso adaptive
con predecesor cuyo padre requiere retención separada. Reducir movimiento
baja ese máximo a 52. La preparación utiliza 3 llamadas UI normales,
frente a 15 en 119. No se aumentan presupuestos. Este recuento no se presenta
como una ejecución de un fixture integral del installer.

Pasan en Debug y Release las comprobaciones compartidas de feedback
(174.314 resultados), fallos no verificados (20.736 escenarios) y operación
(1.024 recorridos), conservando el orden de eventos y la separación de
perfiles. La captura local usa el `PreviewStyles` y el generador de imágenes
de producción, con los recortes y el stage existentes.

El fixture UIKit del Dock ejecuta el installer de producción completo y sus
helpers de material, relleno y transacción, con llamadas escalares contadas
por separado de las llamadas UI. Su máximo medido es 147/180 llamadas UI
normales y 63/64 de cleanup/Restore. El helper de color nombrado es el de producción;
el stub de RGBA rechaza cualquier uso accidental de esa ruta.
Comprueba el cambio real de `presentationLayer.backgroundColor`, relleno
opaco, Reduce Motion, traslación de coordenadas, radio/curvatura del
material, clipping, máscaras, Dock ancho de iPad/landscape y posición.
Los fallos de setters, animación, promoción y excepción conservan el orden,
`zPosition` y textura de los perfiles Glow/Gallery anteriores antes de
retirarlos; una recuperación después de intentar detach se clasifica como
no verificada (`-24`). El renderer no muta el clipping del sistema para los
nuevos estilos.

Restore en 17/18 limpia y verifica las seis etiquetas propias, incluidas
las temporales de staging y rollback, mediante lookup repetido y acotado;
no enumera `subviews` ni `sublayers`. La prueba de 16 vistas con etiquetas
duplicadas utiliza exactamente 63/64 llamadas de cleanup. Si hay más de
16, no declara éxito; una siguiente restauración puede completar la
limpieza. Apply 38/39 rechaza etiquetas transitorias o un par estable
parcial antes de modificarlo, dejando disponible Restore en una sesión
sana. El fixture prueba ambos estilos bajo esos estados y confirma que
el material e iconos del sistema permanecen intactos.

Pasan los contratos nativos de iOS 16 y 26 y las comprobaciones de
staging/Restore de iOS 26. Son contratos de código; el fixture UIKit del
installer completo corresponde al camino 17/18, no a una ejecución
integral de los wrappers o de todos los sistemas físicos.

Release arm64e de Eagle 1.0.8 (120) compila y el IPA verifica identidad,
firma ad hoc, integridad ZIP y los 20 archivos exactos de licencia/créditos.
El rebuild final incorpora el Restore ampliado; sus marcadores
`eagle.aura.signature.contents` y `dock.restore.all` están presentes en el
ejecutable empaquetado. El tag de diagnóstico es
`2026.12.26-eagle-white-orbit-dock-fill`.

Artefacto: `build/Eagle-1.0.8-120-Aura-White-Orbit-Dock.ipa`.
SHA-256: `08621db1976cf50bdffdf46458b0225b0cdaad28f7beeeb6c83f75964a9dfacc`.

Las pruebas locales no sustituyen la validación física del nuevo efecto
ni de la geometría del Dock en el iPhone del usuario.

## Respuesta del usuario

Después de recibir la build 120, el usuario confirmó: «está todo bien,
se aplicaron». Solicitó como siguiente ajuste retirar Pulse del Dock y
cambiar el hilo largo de Eagle por puntos móviles en todo el contorno.
Esta respuesta confirma la aplicación de los efectos de esa prueba;
no se extiende a otros dispositivos, builds o funciones no mencionadas.
