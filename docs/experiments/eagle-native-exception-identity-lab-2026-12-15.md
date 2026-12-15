# Identidad de la primera excepción: bloqueo del recibo nativo

Fecha: 15 de diciembre de 2026. Base: `6c4fdbc3`. Rama aislada:
`experiment/eagle-native-receipt-contract-20261215`. **Análisis y fixture de
laboratorio; ningún cambio en el motor ni aprobación de compatibilidad.**

## Contraejemplo reproducible

`python3 scripts/lab_native_exception_identity_ambiguity.py` comprueba la
fuente actual y construye dos entregas posibles con estados ARM distintos que
el **algoritmo actual atribuye al mismo candidato**:

1. `initRemoteCallForProcessIOS16` permite hasta ocho candidatos en
   `launchd`. Instala `firstExceptionPort` y el mismo `guardCode` en los
   candidatos. El código de guardia usa el mismo target `0xf503`.
2. En una iteración de `rc_ios16_wait_first_exception`, `waitexc` agota sus
   100 ms y el sondeo registra el candidato B como último hilo activo.
3. Antes de la recepción siguiente, puede llegar la excepción de A o de B.
   Ambos entregan un `excmsg` de `EXCEPTION_STATE | MACH_EXCEPTION_CODES` al
   mismo puerto y con el mismo código de guardia. El mensaje contiene estado
   ARM, que podría diferir, pero no un identificador de hilo previamente
   asociado a un candidato. El nombre local del derecho de respuesta es
   opaco y tampoco crea esa asociación.
4. `waitexc` retorna inmediatamente al recibir. La ruta posterior puede
   cambiar `_trojanThreadAddr` a B según el sondeo anterior, aunque haya
   recibido la excepción de A: ese bloque no usa `exc.threadState` ni
   `exc.codeFirst` para atribuir el origen. Una lectura posterior de
   `CPU_ACTIVE_THREAD` observaría una instantánea nueva, no el origen
   inmutable del mensaje.

El fixture pasa cuando encuentra este **contraejemplo del algoritmo actual**,
no cuando el recibo es seguro. Los estados ARM distintos son datos de
laboratorio; el fixture no afirma haber observado dos excepciones físicas con
los mismos bytes. Está anclado a las rutas y campos nativos para fallar si
la arquitectura cambia y se debe revisar el razonamiento. No sustituye los
gates rojos de PAC, `threadsetstate` o limpieza de guardia.

La semántica de XNU coincide con el análisis de la fuente: `EXCEPTION_STATE`
llama a `mach_exception_raise_state` con código y estado, sin pasar un puerto
de hilo; XNU marca `TH_IN_MACH_EXCEPTION` antes de enviar la excepción
([XNU exception.c](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/exception.c)).
Esto no demuestra que todas las versiones de iOS se comporten igual; la
recepción y el readback deberán comprobarse en cada rango admitido.

## Requisito previo al recibo completo

Cada candidato preparado necesita un vínculo **único, registrado antes de
instalar el handler y antes de inyectar guardia**, entre identidad
`task/thread/thread_ro/ctid/generación` y un dato inmutable que llegue en
su excepción. El recibo de preparación debe conservar la preimagen del
handler, guardia y opciones, así como los derechos y recursos de ese
candidato. Al recibir `excmsg`, se debe resolver exactamente un candidato
antes de modificar pila, registros, flags o cualquier guardia. Cero o varios
candidatos posibles significan cuarentena, no selección por actividad de CPU.

Dos rutas de diseño requieren experimento:

- **Puerto de excepción propio por candidato y un port set receptor.** Mach
  documenta que una recepción desde un port set informa el puerto miembro en
  `msgh_local_port`
  ([XNU mach_msg](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/man/mach_msg.html)).
  `python3 scripts/lab_mach_port_set_identity.py` confirmó esta conducta con
  dos puertos y recepción real en este host macOS; no instala un handler ni
  prueba el comportamiento de iOS. Ese miembro podría asociarse con un único
  subrecibo. Hay que comprobar que
  la instalación y lectura posterior de la acción por hilo conserva el puerto
  propio en las rutas directa y de acciones compartidas de iOS 16. La ruta
  actual comparte también acciones desde el dummy thread, por lo que cambiar
  solo el puerto receptor no basta. El teardown debe retener cada puerto y su
  derecho de respuesta según el estado del subrecibo.
- **Código de guardia propio por candidato.** Habría que demostrar en el
  dispositivo que el valor inyectado aparece íntegro en `exc.codeFirst`, que
  no altera la clasificación o severidad de `EXC_GUARD` y que no colisiona
  con otra excepción. Variar el target sintético `0xf503` sin esas pruebas
  sería un cambio de comportamiento sin justificación. Incluso con códigos
  únicos, los fallos de instalación o inyección antes de recibir requieren
  su propio subrecibo y readback.

Leer `thread_get_state`, `TH_IN_MACH_EXCEPTION`, `CPU_ACTIVE_THREAD` o el
estado ARM de los candidatos **después** de recibir puede corroborar un
recibo ya identificado, pero no establece por sí solo una asociación única:
varios candidatos pueden tener el bit establecido, estados iguales o cambiar
de CPU entre lecturas. Registrar previamente SP y registros por candidato
podría dar pistas cuando difieren, pero el hilo sigue ejecutándose entre la
captura y la excepción; no hay en el código actual un mapa ni una prueba de
que esos valores permanezcan invariantes. La firma PAC y el diversificador
del estado de excepción también exigen validar qué comparación sería
semánticamente estable. Tampoco se puede reducir el número de candidatos a
uno por defecto: la ruta actual de `launchd` admite ocho y ese cambio podría
perder una capacidad existente.

## Experimento necesario antes de producción

1. Prototipo aislado con dos candidatos y fallos inyectados de instalación,
   inyección, recepción, firma PC/LR, respuesta y teardown. El host fixture
   debe invocar cuerpos reales, demostrar identidad única en cada respuesta
   y conservar derechos/puertos/stack si hay resultado ambiguo. Debe cubrir
   los ocho `signState` → `statereply`, siete limpiezas y cuatro inyecciones
   existentes, además de `threadsetstate` y `paccleanup`.
2. En un dispositivo de prueba admitido, registrar para cada candidato el
   puerto o código propuesto, identidad anterior, acción y guardia leídas de
   vuelta; al recibir, comprobar puerto miembro/código e identidad del hilo
   originador. Repetir con dos excepciones próximas y con timeout. Verificar
   si el derecho send-once quedó consumido, retornado o incierto tras una
   respuesta fallida, sin destruirlo ni repetir el envío a ciegas, y que no
   quede un helper vivo con su stack liberado.
3. Solo después de un recibo observado de continuación y restauración en el
   mismo hilo, considerar el cambio para el motor. Ni la compilación ni este
   fixture prueban Restore físico o iOS 26.

Hasta entonces la decisión para esta rama es **no promover un parche parcial
de `signState`, `threadsetstate`, `paccleanup` o `clearguardexc`**. Un retorno
`BOOL` o una escritura comprobada localmente no resuelve la atribución del
mensaje, el derecho send-once ni la continuación del hilo afectado.
