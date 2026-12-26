# Aura Studio Eagle: diagnóstico por etapa, build 119

El informe `Eagle-Aura-Diagnostics-2026-12-26T07-49-40.689Z.txt` corresponde
al renderer de 118 en iPhone 16 Pro, iOS 18.6.2 (`22G100`). La paleta termina
correctamente (`signature.palette result=ready colors=5 owned=1`), igual que
el frame de 134 × 44. Después se agota una llamada a `objc_msgSend` a los
5.000 ms y cambia el PID de SpringBoard. El informe registra un reinicio y
la operación no verifica ni publica el efecto.

Por tanto, 118 no resuelve todavía la aplicación física del tema Eagle.
El fallo restante no puede localizarse solo con `fallback.style failed`,
porque esa etapa agrupa los setters de la vista/capa y el staging del vector.

119 añade etapas separadas para el estilo base, la creación del shape, el
patrón, el archivo/decoder del path, los setters y la incorporación de la
capa. También detiene el estilo Eagle ante el primer setter fallido, sin
publicar la capa ni intentar el vector con una sesión no verificada.
Los límites de llamadas, los tiempos de espera y la apariencia se conservan.

La prueba UIKit local de 118 pasa. Una prueba adicional separa las llamadas
escalares en un worker y los despachos de UI en el hilo principal; tampoco
reproduce el timeout físico. Los resultados locales no prueban una causa
concreta en iOS 18 ni sustituyen el informe del dispositivo.

La prueba normal del worker ejecuta el header y los helpers comunes de
producción con 198 llamadas escalares y 40 despachos UI, conservando el
staging separado hasta adjuntar la vista. Pasa la animación y su lectura de
vuelta. Un modo opcional introduce un pool por mensaje de forma sintética;
detecta una dependencia de vida de un número en el estilo común, pero no
acredita que ese límite exista en el transporte real. Glow y Rainbow
funcionan en 118 según el usuario; no se atribuye a esa prueba sintética el
fallo exclusivo de Eagle.

Release arm64e de Eagle 1.0.8 (119) compila. El paquete verifica identidad,
firma ad hoc, integridad ZIP y los archivos de licencia/atribución. Pasan el
fixture UIKit con setters fallidos, los 15.048 casos de geometría y las
comprobaciones de feedback en Debug y Release.

**119 es una compilación para localizar el fallo restante, no una corrección
física confirmada.** Una repetición puede volver a producir el reinicio
observado. El informe con las nuevas etapas es necesario antes de atribuir el
fallo al decoder, a Core Animation o a un setter concreto.

## Resultado recibido de la prueba física

`Eagle-Prepare-Diagnostic-20261226-101008.txt` sí corresponde al tag de
119 (`2026.12.26-eagle-vector-stage-trace`). En la operación `2B4A4969`,
todos los setters del estilo base terminan correctamente, igual que el
archivo, la transferencia y el decode del path. La última etapa iniciada
es `signature.setter selector=setPath:`. Esa llamada agota los 5.000 ms;
SpringBoard pasa de PID 224 a 503 y Eagle abre el bloqueo de seguridad.
No se acredita con ese dato la causa interna del bloqueo, pero sí se
localiza la operación que no termina en este dispositivo.

El usuario también confirmó que Glow y Rainbow funcionaron en 118. El
siguiente diseño de Eagle sustituye la asignación remota de ese path por
fotogramas locales y el mecanismo de imágenes ya utilizado por Gallery.
No es necesario repetir la prueba vectorial de 119.
