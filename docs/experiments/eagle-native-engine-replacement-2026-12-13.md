# Sustitución del motor nativo de Eagle: evaluación y puertas de promoción

Fecha: 2026-12-13. Base de trabajo: `d98adf11` (`integration/eagle-general-visual`).
Esta evaluación se desarrolla en `experiment/eagle-native-engine-boundary`; las
ramas originales y el motor que utiliza la comunidad permanecen disponibles.
Los resultados de repositorios externos son una inspección de fuentes públicas,
no una ejecución de esos motores en Eagle ni una opinión legal definitiva.

**Decisión actual:** conservar la integración DarkSword de Eagle como ruta
general, reducir su acoplamiento y usar Cyanide como primera referencia de
mejoras concretas. No promover un reemplazo hasta disponer de procedencia
verificable y resultados físicos superiores por dispositivo y build.

## Qué significa independencia en este proyecto

DarkSword es una técnica y una familia de implementaciones; no es una invención
exclusiva de Lara. Eagle puede mantener su propio contrato, integración,
diagnósticos, selección por dispositivo y restauración sin atribuirse la autoría
de la técnica ni borrar la procedencia del código que conserve. La independencia
de la aplicación es mayor que la del motor nativo: la [auditoría anterior](eagle-next-architecture-audit.md)
registra la comparación entre ramas y las
funciones conservadas.

Hoy `EaglePrepareEngine` define Prepare, primitivas, VFS y sandbox, pero
`EaglePrepareEngineRegistry` solo registra `EagleDarkSwordPrepareEngine`.
En la base `d98adf11`, `EagleAccessManager` instalaba ese motor pero conservaba
implementaciones DarkSword fijas para tokens y APFS. `RemoteCall.m`,
`pe/vfs.m`, `pe/sbx.m`, `pe/apfs.m`,
`utils.m` y otras unidades nativas llaman a `ds_*` directamente. También hay
usos directos en `fetchkcache.swift`, `EagleAccessView.swift` y `ToolsView.swift`
en la base auditada. Cambiar solo `ds_run()` o el nombre del motor dejaría a los
consumidores usando el estado anterior y podría anunciar Prepare como listo
antes de que sus servicios funcionen.

## Alternativas públicas examinadas

| Proyecto | Cobertura y procedencia observadas | Decisión de integración |
| --- | --- | --- |
| [opa334/darksword-kexploit](https://github.com/opa334/darksword-kexploit) | Reimplementación de entrada DarkSword; el README reconoce la procedencia de la cadena. No se encontró licencia en el repositorio. | Referencia de comportamiento; no copiar código sin aclarar derechos. No cubre por sí solo todos los servicios de Eagle. |
| [wh1te4ever/darksword-kexploit-fun](https://github.com/wh1te4ever/darksword-kexploit-fun) | Añade componentes como RemoteCall y escape del sandbox; no se encontró licencia. | No incorporar archivos solo porque el repositorio es público. |
| [Cyanide](https://github.com/kolbicz/Cyanide) | Incluye entrada, vnode/VFS, sandbox, RemoteCall y persistencia. Su [README](https://github.com/kolbicz/Cyanide/blob/main/README.md) identifica las ramas anteriores y aportes de Lara; la raíz declara [AGPL-3.0](https://github.com/kolbicz/Cyanide/blob/main/LICENSE). | Mejor candidato funcional para estudiar cambios concretos. Su licencia de raíz no aclara por sí sola los derechos de cada archivo heredado. No se ha demostrado una mejora de estabilidad dentro de Eagle. |
| [Dopamine 3.x](https://github.com/opa334/Dopamine) | Declara [MIT](https://github.com/opa334/Dopamine/blob/3.x/LICENSE.md) en la raíz e incluye una versión de DarkSword y una adaptación de ClearSword; esta última no publica licencia en su repositorio original. Su flujo de *jailbreak* no es el Prepare completo de Eagle. | Comparar la capa kernel y sus pruebas, sin importar una arquitectura de *jailbreak* ni presumir que la licencia raíz cubre todo código anterior. |
| [W0lfSword](https://github.com/kaffeindecaf/W0lfSword) | [MIT](https://github.com/kaffeindecaf/W0lfSword/blob/main/LICENSE) para los aportes propios, con reserva explícita de licencias de terceros en el [README](https://github.com/kaffeindecaf/W0lfSword/blob/main/README.md). RemoteCall y vnode conservan encabezados de `darksword-kexploit-fun`. | No tratarlo como sustituto completo de licencia MIT. Evaluar aportes propios y su procedencia archivo por archivo. |
| [ClearSword](https://github.com/TheRealClarity/ClearSword) | Port próximo a la cadena original; no se encontró licencia. | Referencia de estudio, sin incorporación directa. |

La actividad de un repositorio no equivale a una tasa de éxito. En sus
[notas de v1.31.0](https://github.com/kolbicz/Cyanide/releases/tag/v1.31.0),
Cyanide describió aproximadamente un reinicio por cada dos intentos en A18/M4.
[v1.41.0](https://github.com/kolbicz/Cyanide/releases/tag/v1.41.0) incorpora
cambios posteriores, pero no publica una medición comparable. Los informes
[#25](https://github.com/kolbicz/Cyanide/issues/25),
[#26](https://github.com/kolbicz/Cyanide/issues/26) y
[#27](https://github.com/kolbicz/Cyanide/issues/27) incluyen respectivamente
un Prepare logrado en iPad M4, un reinicio en Process Viewer y temas aplicados
con regresión al bloquear en iPhone 16 Pro con iOS 26.0. Son reportes externos,
no pruebas de Eagle ni reproducciones nuestras. No se puede concluir que
Cyanide sea más estable para los usuarios de Eagle.
Su `persistence.m` se presenta como persistencia KRW de estilo Lara, otra razón
para no llamar independiente a un intercambio directo del repositorio.

La [guía de licencias de GitHub](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/licensing-a-repository)
aclara por qué la visibilidad pública y la posibilidad de hacer fork no
conceden por sí solas derechos de redistribución. Eagle seguirá conservando las
atribuciones y las obligaciones AGPL del código derivado que permanezca, aunque
se reemplace la ejecución del motor. Véanse el `README.md` y `LICENSE` locales.

## Contrato que debe cubrir el reemplazo

1. Entrada nativa y prueba de primitivas en el mismo intento: código de retorno,
   `proc`/`task` propios, base y slide del kernel, lecturas acotadas y escrituras
   con comprobación. Un resultado de `ds_run()` equivalente no basta.
2. Datos de compatibilidad ligados a modelo y build exactos. No reutilizar
   offsets de otra compilación ni declarar VFS/sandbox listos sin comprobarlos.
3. VFS, vnode/APFS, tokens de sandbox, RemoteCall y captura de kernelcache deben
   consumir el backend seleccionado. Los helpers específicos de DarkSword,
   incluidos los de punteros PAC/SMR y socket, deben tener un contrato propio o
   quedar confinados al adaptador heredado.
4. Mantener el cierre serializado de la sesión remota, la cuarentena tras
   timeout o limpieza fallida y una sola entrada nativa por intento. No lanzar
   automáticamente un segundo exploit después de un fallo del primero.
5. Mantener bundle ID, almacenamiento, preferencias, respaldos y restauración
   selectiva. La selección de motor no debe perder personalizaciones existentes.

La admisión de Prepare en iOS 26.0/26.0.1 para hardware elegible es solamente
permiso para intentar acceso. [La auditoría de iOS 26](eagle-next-architecture-audit.md#la-diferencia-real-de-ios-260)
explica por qué
los efectos de Island/Dock y su restauración necesitan pruebas separadas; cambiar
el motor no resuelve por sí solo el renderizador de esas versiones.
[Apple documenta correcciones de seguridad en iOS 26.1](https://support.apple.com/en-us/125632),
de modo que tampoco se debe extender automáticamente la ventana de Prepare por
adoptar otra implementación.

## Orden de trabajo y evidencia exigida

1. Inventariar y reducir llamadas directas a `ds_*` fuera del adaptador. La base
   `d98adf11` tenía 374 referencias de llamada en 16 archivos fuera del motor;
   `scripts/verify_eagle_engine_native_boundary.py` impide que aumenten sin
   revisión. Este recuento es una medida de acoplamiento, no de seguridad.
   Añadir un backend nativo de Eagle con contrato estable y un adaptador DarkSword que
   conserve el comportamiento actual. Migrar cada consumidor con verificadores
   de regresión útiles antes de registrar otro candidato.
2. Seleccionar mejoras concretas de una alternativa solo si su procedencia y
   permiso de distribución son claros. Registrar archivo, titular, licencia,
   modificación y prueba correspondiente. El contrato de Eagle debe poder
   rechazar un backend incompleto antes de tocar VFS o RemoteCall.
3. Probar el candidato en una ruta de laboratorio cerrada por modelo, versión y
   build exactos. Mantener la ruta comunitaria existente como opción separada;
   no cambiar la selección general a partir de un README o un build exitoso.
4. Por cada tupla física, registrar Prepare, offsets, VFS, sandbox, RemoteCall,
   aplicación, lectura del destino y restauración para cada efecto. Registrar
   reinicios, panics, consumo de memoria, batería y fallos repetidos. Promover
   solo los efectos comprobados; una vista previa y un retorno `0` no bastan.

**Estado de esta rama:** evaluación y reducción progresiva de dependencias.
Ningún motor alternativo ha sido incorporado, ejecutado o validado en un iPhone
por este trabajo. La sustitución completa y la compatibilidad física siguen
pendientes de procedencia verificable y pruebas en los dispositivos de la
comunidad.

## Cambio y comprobación de esta iteración

`ToolsView` mostraba `ourproc` y `ourtask` con llamadas directas a DarkSword.
Ahora usa `EagleKernelPrimitiveAccess` a través de `EagleAccessManager`, que
solo entrega direcciones si Prepare está listo. DarkSword sigue suministrando
los mismos valores y el cero se representa como `N/A`. El inventario de llamadas
directas fuera del adaptador pasó de **374 en 16 archivos a 372 en 15**. Las
lecturas de archivos de `FileView` ya usan una captura del motor seleccionado;
sus antiguas closures de lectura en `EagleFileContentServices.live` no se
ejecutan en el flujo actual, por lo que no se alteraron solo para reducir el
recuento.

El contrato `EaglePrepareEngine` exige ahora adaptadores de tokens y APFS.
`EagleAccessManager` los toma del motor seleccionado, sin conservar los de
DarkSword tras un cambio de motor. Una operación `sbxelevate` encolada retiene
el adaptador que estaba seleccionado al solicitarla. La prueba
`verify_prepare_engine_components.py` ejecuta los métodos reales del manager
con motores simulados distintos e incluye ese cambio de motor mientras la
operación está en cola. Esto cierra una dependencia de composición, pero las
implementaciones nativas de RemoteCall, VFS y APFS siguen ligadas a DarkSword.

Pasaron `verify_tools_access.py`, `verify_prepare_cleanup.py`, las 50 matrices
de `verify_prepare_matrices.sh`, `verify_prepare_engine_components.py`, el
nuevo verificador de dependencias y
`git diff --check`. También compiló `Eagle` Debug para iOS genérico con
`CODE_SIGNING_ALLOWED=NO`. Estas comprobaciones verifican el código y el
enrutamiento simulado; no prueban la ejecución de un motor ni un efecto físico.

## Segunda revisión de estabilidad y alcance

Un segundo intento de `vfs_init()` podía conservar `g_ready`, el estado del
namecache y direcciones del intento anterior. El adaptador Swift aceptaba
`returnCode == 0 && vfs_isready()`; como `vfs_init()` puede devolver cero cuando
no encuentra proceso, ese estado residual podía producir un falso listo. Ahora
se limpia al comenzar cada inicialización bajo `EagleVFSOperationGate`. El
verificador `verify_vfs_prepare_reset.py` ejecuta la función nativa extraída en
una secuencia éxito → fallo y comprueba que se conserva la semántica existente
de sobrescritura sin listado. El coordinador Swift también retira los estados
`vfsready` y `sbxready` mientras repite cada etapa, antes de publicar un nuevo
resultado. Pasaron el fixture de Prepare, la prueba VFS y el build iOS sin
firma; no hay ejecución física de esta revisión.

La comprobación del laboratorio privado A18 ya toma proceso, tarea y base viva
del motor seleccionado. El alcance `.kernelStageOnly` permanece **bloqueado**
por `EaglePrepareEngineRegistry`: permitirlo en el registro actual también
abriría `mgr.run()` a otros llamadores sin impedir VFS/sandbox. Su activación
requiere una ruta de ejecución aislada que se detenga tras verificar el kernel.
Un fixture comprueba que el alcance limitado no entra a `ds_run` ni inicia
sesión o registro de intento público. La vista privada compiló con
`EAGLE_A18_PREPARE_LAB`, pero el laboratorio no fue ejecutado en hardware.

La auditoría de `darksword.m` muestra riesgos que **no se corrigieron en esta
rama**: los buscadores `pe_v1` y `pe_a18` contienen reintentos sin límite y
devuelven `void` aun tras errores de asignación; `surface_mlock` registra como
máximo 4096 referencias a IOSurface, mientras el camino A18 prepara muchas más
entradas. La retención de esas superficies puede ser necesaria durante la
adquisición de KRW. Liberarlas o limitar pasadas sin medir intentos exitosos,
fallos y reinicios en los dispositivos afectados podría reducir compatibilidad.
`ds_run()` reinicia su bandera de listo, pero conserva otras direcciones
globales; se necesita una identidad de intento y verificación fresca antes de
usar otro backend. Estos son hallazgos de código, no causas físicas confirmadas
de un reinicio específico.

Una selección nativa global tampoco sería segura: el coordinador instala el
motor Swift antes de destruir la sesión RemoteCall anterior. El contrato nativo
futuro debe mantener el backend anterior ligado a esa sesión hasta terminar su
limpieza, y solo entonces publicar el nuevo intento. La comparación
[Cyanide v1.31→v1.41](https://github.com/kolbicz/Cyanide/compare/v1.31.0...v1.41.0)
no demuestra un arreglo A18 trasladable a Eagle; por ello no se copió código
ni se modificó la selección comunitaria.

## Tercera revisión: preparación conjunta y sondeos de sandbox

La pantalla de diagnóstico llamaba a `vfsinit()` y `sbxescape()` uno detrás de
otro sin esperar al worker de VFS. Su acción “Initialize System” ahora espera
el resultado de VFS antes de iniciar sandbox, conserva la posibilidad de
intentar sandbox cuando falla solo VFS y evita repetir una etapa que ya esté
lista. Se bloquea también bajo depurador como las acciones individuales. La
prueba `verify_eagle_hybrid_prepare_sequence.py` retrasa el callback y
comprueba el orden, los fallos independientes y la reutilización de etapas.

Dos sondeos de acceso en `pe/sbx.m` creaban archivos con nombres previsibles y
`O_TRUNC` en `/var/mobile` y Preferences. Una entrada existente o un enlace
simbólico podía recibir el truncamiento. La [guía de programación segura de
Apple](https://developer.apple.com/library/archive/documentation/Security/Conceptual/SecureCodingGuide/Articles/RaceConditions.html)
recomienda creación exclusiva y nombres aleatorios para estos casos. Ahora
ambos sondeos usan nombre aleatorio, `O_EXCL|O_NOFOLLOW`, comprueban tipo y
enlace del archivo, y exigen escritura completa y borrado/cierre exitosos.
El probe inicial distingue tres resultados: acceso comprobado, denegación de
permiso (`EACCES`/`EPERM`) y error inconcluso. Un fallo de recursos, colisión o
limpieza **detiene el intento antes de mutar `ucred`**. El verificador nativo
extrae el gate real y prueba archivos existentes, enlaces, errores y ausencia
de mutación en esos casos. Esto no prueba aún los permisos en un iPhone real.

`ds_run()` también comprueba ahora la asignación de su buffer inicial antes de
escribirlo o entrar al exploit. Un fixture fuerza `calloc == NULL` y verifica
el fallo temprano; el camino de asignación correcta sigue llamando y limpiando
como antes.

Sigue pendiente un riesgo diferente: tras comenzar `sbx_escape_impl`, los
parches de extensiones y clases del kernel se aplican antes del sondeo final.
Si ese sondeo falla, la función devuelve error sin revertir cada mutación. Una
reversión segura necesita un recibo de valores originales, lectura posterior y
prueba física; no se infiere del nuevo sondeo. También permanecen en laboratorio
los límites de los bucles de DarkSword, los índices de sockets y las referencias
IOSurface sin seguimiento. No se cambió el motor que seleccionan las versiones
comunitarias ni se amplió la matriz de iOS.

### Verificación integrada de esta ronda

`verify_release_suite.py` pasó **300 de 304** verificadores en la primera
ejecución; los cuatro restantes comparaban `darksword.m`, `EagleAccessManager`
o `ToolsView` completos con referencias anteriores a los cambios revisados.
Se actualizaron con sustituciones exactas o un diff comprobado por hash,
conservando el resto de cada comparación, y el reintento pasó **4 de 4**.
Resultado conjunto: **304 de 304 verificadores ejecutados**; el runner declara
ocho exclusiones explícitas, incluidas pruebas que requieren artefactos o
simulador específico. Pasaron builds iOS genéricos sin firma: Debug y Release
con `ARCHS=arm64e`. La suite no ejecuta Prepare ni comprueba efectos y
restauración en un dispositivo físico.

## Cuarta revisión: traspaso de Prepare y propiedad de sesiones remotas

La revisión continuó en la rama aislada `experiment/eagle-backend-handoff`,
creada desde `48136100`, sin alterar la rama comunitaria ni registrar otro
motor. `EaglePrepareStartCoordinator` antes instalaba el motor Swift y sus
callbacks antes de desmontar la sesión `RemoteCall` anterior. Ahora conserva
la selección pendiente: `EaglePrepareRunCoordinator` desmonta primero en un
worker, instala el motor y configura callbacks en el hilo principal tras un
resultado correcto, y solo entonces entra a código nativo en otro worker. Si
la limpieza falla, retiene la sesión en cuarentena, mantiene Prepare no listo
y no activa el motor pendiente. El fixture comprueba el orden exacto, el estado
durante una limpieza detenida, la ruta fallida y la desaparición del host.

`RemoteCall` ejecutaba `destroyRemoteCall` otra vez desde `dealloc` después de
una limpieza explícita. En iOS 16, esa segunda pasada podía restaurar las
acciones de excepción registradas por una sesión posterior, pues el diario
era global al proceso. El desmontaje ahora conserva un resultado terminal,
incluso cuando falla, y una llamada repetida no toca otra vez el transporte.
El diario de restauración iOS 16 pertenece a cada objeto `RemoteCall`. Una
prueba compila y ejecuta los métodos reales con dos sesiones y comprueba que
cada una restaura solo sus entradas. OTA y Screen Time conservan en cuarentena
sus sesiones `launchd` si falla el desmontaje y devuelven error; antes
ignoraban ese resultado. Sus métodos de limpieza también se ejercitan con
sesiones simuladas de éxito y fallo.

Estas correcciones **no constituyen todavía una reserva nativa común**. La
admisión Swift de Prepare observa su almacén de SpringBoard, pero OTA, Screen
Time y algunas operaciones de daemons crean otras sesiones. Para sustituir el
backend se necesita un registro nativo que impida nuevas sesiones durante el
traspaso, espere sin bloquear el hilo principal a que no haya usos ajenos,
desmonte la sesión conocida y revalide el estado antes de entrar al nuevo
motor. Incluso entonces, cada `RemoteCall` y sus helpers deberán conservar un
contexto de primitivas propio durante toda su vida. Sus llamadas directas a
`ds_*` y el KRW global persistente impiden declarar independencia completa.
No se abrió una ruta alternativa ni se amplió la matriz de compatibilidad.

Pasaron los 34 casos de `verify_prepare_cleanup.py`, su caso
`DISABLE_REMOTECALL`, `verify_remote_call_ios16_restore.py`,
`verify_remote_call_destroy_idempotent.py`,
`verify_auxiliary_remote_cleanup.py`, las pruebas de OTA y Screen Time, las
50 matrices de Prepare, `verify_eagle_native_names.py`, el comprobador de
dependencia nativa y builds Debug y Release iOS `arm64e` sin firma. La
comprobación de nombres nativos conserva ahora un hash exacto del
`RemoteCall.m` revisado y sus fixtures de comportamiento; la referencia histórica de
«solo cambiar nombres» ya no describía el archivo después de correcciones
anteriores. Ninguna de estas pruebas demuestra aplicación, restauración o
ausencia de reinicios en un dispositivo físico, especialmente en iOS 26.

## Quinta revisión: reserva nativa de RemoteCall

La rama aislada `experiment/eagle-native-lease` parte de `3021f29a`. El módulo
Eagle `EagleNativeRemoteLease.h/.c` registra cada sesión `RemoteCall` antes de
su primera operación sobre DarkSword. Prepare adquiere una reserva no
bloqueante antes de retirar la sesión anterior o cambiar sus indicadores.
Solo admite esa sesión conocida; verifica su cierre antes de entrar a
`ds_run()`. Un mutex breve protege el registro y la admisión, sin esperar bajo
el mutex ni bloquear el hilo principal mientras se desmonta una sesión.

DarkSword llama sincrónicamente a `transfer_krw_to_launchd()` dentro de
`ds_run()`. Esa transferencia crea una sesión `RemoteCall`; prohibir todos los
constructores durante Prepare habría roto una función existente. La reserva
autoriza exactamente una construcción interna en el worker del intento,
después del cierre de la sesión antigua. Prepare mantiene su puerta hasta
verificar la primitiva y la cierra en el mismo callback del hilo principal que
publica el estado. Si el desmontaje informa un estado inseguro o el intento deja recursos registrados,
la admisión nativa queda cerrada hasta reiniciar Eagle. Si la limpieza de un
inicializador fallido no es segura, el objeto se conserva en cuarentena aunque
el llamador solo reciba `nil`. Lecturas, escrituras y llamadas
remotas rechazan un objeto ya destruido y se sincronizan con su desmontaje.

OTA y Screen Time adquieren la misma reserva de operación antes de tocar
preferencias o procesos. Si Prepare está activo, devuelven fallo sin comenzar
la mutación. Cada ruta libera su reserva al terminar o al lanzar una excepción.
La interfaz sigue haciendo lectura posterior para mostrar posibles cambios
parciales de una operación que sí llegó a comenzar.

El módulo cubre **sesiones RemoteCall y las operaciones inscritas**, no todo
trabajo KRW/VFS. `fetchkcache`, descifrado y otros consumidores nativos
requieren una admisión propia antes de poder declarar exclusividad general.
Además, `krw_sockets_leak_forever()` conserva primitivas globales después de
Prepare; un registro vacío de sesiones no permite sustituir con seguridad el
backend. La ruta comunitaria sigue usando DarkSword y no se abrió otro motor
ni se amplió la matriz de compatibilidad.

Pasaron 38 escenarios del fixture de Prepare, incluidos rechazo previo a
mutación, permiso de persistencia interna y fallos de cada fase; la prueba C
ejecuta la reserva real con dos hilos y 200 carreras de admisión. Pasaron
también los wrappers reales de OTA/Screen Time con efectos simulados, las
50 matrices de Prepare y builds iOS Debug y Release `arm64e` sin firma.
Estas pruebas acreditan orden y compilación, no aplicación física, ausencia
de reinicios ni funcionamiento de iOS 26 en los modelos de la comunidad.
La suite integrada ejecutó **309/309 verificadores**, con ocho exclusiones
declaradas. Se inició antes de las dos mitigaciones finales de inicialización
parcial; después de ellas se repitieron las pruebas focalizadas de Prepare,
RemoteCall, reserva, OTA/Screen Time y el build Release. El resultado de la
suite no se presenta como una ejecución integral del último snapshot.

### Puertas pendientes para promover esta reserva

Una auditoría adversarial encontró rutas donde `destroyRemoteCall` puede
informar éxito sin demostrar que desapareció toda referencia remota a sus
puertos. En esta rama se mitigaron dos fallos de inicialización parcial:
un hilo extra creado antes de `_success` y un intento de instalar el primer
puerto de excepción ahora obligan a cuarentena si no hubo sesión inicializada.
El fixture del método nativo real reproduce ambos casos y comprueba que los
puertos no se destruyen ni la reserva se libera como limpia.

Persisten problemas de la implementación iOS 16: el registro de restauración
admite 16 entradas mientras el barrido puede examinar más candidatos; al
llenarse solo registra un mensaje. Una acción original puede capturarse
después de reanudar el helper. La restauración borra entradas aunque falle
una escritura aunque el helper sí compara la lectura posterior. Un timeout de excepción puede
dejar un mensaje pendiente. En la ruta general tampoco hay recibos de todas
las acciones de excepción instaladas en candidatos; responder al primer
mensaje o solicitar `pthread_exit` no demuestra que cada handler se retiró.
Corregirlo requiere registrar el estado previo de cada hilo, restaurarlo y
verificarlo antes de considerar limpia una sesión, con pruebas físicas de
fallo y reintento. **La reserva permanece experimental y no habilita aún un
segundo motor ni una promoción comunitaria.**

Mientras la reserva esté contaminada, OTA y Screen Time también rechazan
acciones de restauración hasta reabrir Eagle. Esto evita otra operación
nativa sobre estado incierto, pero exige un mensaje claro y prueba de
restauración posterior en dispositivo antes de promover el cambio.

### Sexta revisión: recibos de excepción de iOS 16

La rama `experiment/eagle-exception-receipts` conserva las ramas anteriores y
prueba una política más estricta de limpieza. Captura el puntero original a
la tabla de acciones antes de reanudar el helper, junto con el hilo,
`thread_ro` y su identificador `ctid`. Rechaza el intento si el registro de 16
entradas se llena o si la lectura del puntero original devuelve cero: el
motor no distingue ese valor de un fallo de lectura. Antes de escribir el
valor anterior, vuelve a comprobar la identidad y pertenencia del hilo al
proceso. Solo intenta restaurar cuando el puntero cambió y `EXC_GUARD`
identifica un puerto de Eagle. Si el puntero sigue igual, conserva el recibo:
la tabla podría haberse modificado internamente. Una escritura fallida o un
recibo sin resolver mantiene los puertos y contamina la reserva nativa. El
mutex temporal del helper se restaura y se
comprueba también cuando se agotan las búsquedas; un helper todavía en kernel
se considera fallo. La ruta de respaldo que modifica el puerto del hilo dummy
también contamina la reserva: todavía no posee una restauración verificada.

**Esta prueba cambia deliberadamente el comportamiento en iOS 16:** una
sesión con hilo remoto adicional conserva el recibo de ese hilo después de
enviar `pthread_exit`, porque la respuesta no demuestra que el hilo terminó.
La sesión queda en cuarentena y Prepare, OTA y Screen Time no pueden iniciar
otra operación nativa hasta reiniciar Eagle. Los recibos retenidos son
evidencia de un estado incierto, no una restauración recuperable en la misma
sesión. Esta política evita declarar una limpieza que no se comprobó, pero
impide promover esta rama para la comunidad mientras no exista confirmación
fiable de salida y restauración en dispositivos físicos.

Siguen pendientes los recibos de la ruta no iOS 16, la posible llegada tardía
de una excepción después de un timeout, y la atomicidad frente a cambios
concurrentes de acciones dentro de un mismo bloque de zona. Para tablas
cambiadas, la comprobación de propiedad inspecciona `EXC_GUARD`; los otros
cuatro tipos instalados necesitan recibos y verificación completos. `ds_kread64`
no propaga el fallo de su lectura nativa; rechazar cero evita una falsa
confirmación concreta, pero no convierte la lectura posterior en prueba
absoluta. Las pruebas de
código y un build sin firma no demuestran compatibilidad ni estabilidad en
iOS 26 o en los modelos de los testers.

El inventario de llamadas directas a DarkSword en `RemoteCall.m` pasa de 143
a 154 por las lecturas de identidad, recibos y comprobaciones de limpieza.
Esto es una deuda adicional de la ruta experimental, no un avance en la
independencia del motor. El límite del verificador se actualizó solo para
estas llamadas revisadas; la rama de uso comunitario no recibió el cambio.

El build Release iOS `arm64e` sin firma terminó correctamente. Los fixtures
extraen y ejecutan los métodos nativos reales de recibo y destrucción con
hilos reciclados, lectura cero, puntero sin cambio, escritura fallida,
desbordamiento y cuarentena; ambos pasaron. La suite integrada comenzó
mientras aún se ajustaban el código y los fixtures: registró **306/309** y
ocho exclusiones explícitas. Los tres fallos fueron el inventario de llamadas
directas, la huella exacta del archivo nativo y el fixture de destrucción;
repetidos sobre el estado final, pasaron **3/3**. No se presenta esa primera
ejecución como una suite íntegra del último snapshot ni como prueba física.

### Séptima revisión: lecturas KRW con resultado verificable

La rama `experiment/eagle-checked-krw` agrega `ds_kread_checked` y
`ds_kread64_checked` sin cambiar las firmas ni los resultados de las lecturas
heredadas. La ruta nueva valida tamaño y dirección antes de bloquear, conserva
el mismo mutex durante la selección del objetivo y la lectura, y devuelve
`false` si falla un socket o la longitud recibida no coincide con la
solicitada. Copia el resultado al llamador solo después de liberar el mutex;
así distingue un cero leído correctamente de un fallo que antes también
parecía cero. La ruta heredada ya no deja el mutex tomado al rechazar una
lectura mayor de 32 bytes.

El diario iOS 16 de RemoteCall usa la nueva ruta para capturar y comprobar
el puntero de acciones y para leer el bloque completo antes de reescribirlo.
La escritura exige que ese bloque aún contenga el puntero esperado; la ruta
de respaldo del hilo dummy también exige lecturas confirmadas y que el valor
coincida con el recibo. Esta comparación reduce una carrera entre lecturas,
pero no convierte la escritura de zona en una operación atómica.
La comprobación de propiedad de `EXC_GUARD` exige ahora objetos de puerto
válidos: dos lecturas fallidas que devolvieran cero ya no pueden coincidir
como si fueran el handler de Eagle.
Un fallo de lectura impide la escritura o deja el recibo pendiente y conserva
la cuarentena. Un puntero original cero puede registrarse solo si el socket
confirmó la lectura. La longitud exacta exigida por la nueva API puede
rechazar un dispositivo cuyo `getsockopt` informe otra longitud; aún falta
medirlo en hardware. `g_ds_ready` solo indica estado y no sustituye la
reserva nativa frente a operaciones concurrentes.

Esta mejora protege una ruta concreta, pero sigue usando DarkSword y no
demuestra salida del hilo remoto, restauración de los cinco tipos de
excepción, compatibilidad con iOS 26 ni independencia del motor. No habilita
un segundo backend ni se promueve a la versión comunitaria.
El inventario de llamadas directas en `RemoteCall.m` aumenta de 154 a 155
por la lectura comprobada adicional del respaldo del hilo dummy.

La compilación Release sin firma para iOS `arm64e` terminó correctamente.
La suite integrada pasó **311/311** comprobaciones sobre este snapshot; el
runner registra otras ocho exclusiones que necesitan artefactos o un entorno
especial. Los fixtures ejecutan las funciones nativas extraídas y cubren
lecturas parciales, fallos de socket y bloqueo, cero válido, contención entre
hilos, identidad del puerto, restauración y cuarentena. Ninguna de estas
comprobaciones acredita una restauración en un iPhone físico ni habilita
iOS 26 por sí sola.

### Octava revisión: fallos parciales del handler fuera de iOS 16

La rama `experiment/eagle-non16-exception-quarantine` conserva la base de
lecturas comprobadas y evita que una inicialización continúe cuando pudo
quedar instalado un handler en un hilo anterior. Si el helper de
`thread_set_exception_ports` pudo reanudarse pero el método no observa el
intercambio esperado, la sesión se marca insegura. También se detiene tras
un fallo de `injectguardexc` posterior a un setter que informó éxito. La
misma regla corta el reintento del segundo puerto cuando su primer intento
dejó el estado incierto. El teardown conserva ambos puertos y contamina la
reserva nativa en estos casos, incluso si un llamador llegara a marcar la
sesión como inicializada.
Una sesión así tampoco vuelve a intentar retirar el handler principal ni
cancela el hilo dummy que todavía podría usar el helper.

El indicador de éxito heredado del setter sigue significando únicamente
que se intentó la escritura del `tro` en la pila del helper. No confirma la
instalación o retirada física del handler en el hilo remoto. Del mismo modo,
la respuesta a `pthread_exit` con timeout negativo no confirma la salida
del hilo. Una solución completa requiere recibos de los handlers, lectura
posterior y prueba de terminación del hilo por versión y dispositivo. La
restauración heredada del hilo original todavía responde a un mensaje del
primer puerto sin comprobar la identidad de su hilo; permanece como límite
explícito de esta rama de laboratorio. Esta
revisión permanece aislada y no autoriza afirmar compatibilidad física con
iOS 26 ni independencia de DarkSword.

El build Release sin firma para iOS `arm64e` y la suite integrada terminaron
correctamente: **311/311** comprobaciones, con ocho exclusiones declaradas.
El fixture ejecuta el teardown nativo real con una sesión limpia y varias
sesiones inciertas; comprueba puertos, hilo dummy, limpieza remota,
cuarentena e idempotencia. Para los puntos de fallo del setter y la
inicialización comprueba la estructura del código, sin ejecutar un setter
remoto ni reproducir una carrera real. Esas pruebas y la compilación no
sustituyen las pruebas físicas de aplicación, restauración y reinicio.

### Novena revisión: propiedad del hilo auxiliar en el reintento

La rama `experiment/eagle-dummy-lifetime` corrige el reintento del segundo
puerto fuera de iOS 16. Antes se sustituían el puerto Mach, la dirección y
el `tro` del hilo dummy, pero `_dummyThread` seguía apuntando al primer
hilo: la limpieza cancelaba el anterior y perdía el nuevo. Ahora el segundo
candidato se valida en variables locales; el anterior queda registrado como
`_retiredDummyThread` y los cuatro campos activos se publican juntos. Un
candidato todavía en validación se conserva como `_pendingDummyThread` hasta
publicarlo o solicitar su cancelación, incluso si una lectura nativa lanza
una excepción. La limpieza normal solicita cancelar los dos hilos seguidos;
si conserva los puertos por cuarentena, conserva también los hilos que los
pueden respaldar. Si la cancelación pendiente vuelve a fallar durante el
teardown, la reserva queda contaminada.

La creación inicial y el reintento ya no leen `tro` ni `ctid` desde una
dirección de hilo nula. Esta revisión corrige la pérdida de seguimiento del
reintento; `pthread_cancel` sigue sin ser una prueba de terminación. La
adquisición inicial aún usa puertos e hilo locales antes de publicarlos en
la sesión, de modo que una excepción nativa en esa ventana necesita una
limpieza acotada adicional. Tampoco resuelve la identidad del hilo de la
excepción, la confirmación del setter remoto ni la salida del hilo extra.
Permanece en laboratorio sin afirmar efectos físicos ni compatibilidad con
iOS 26.

El build Release sin firma para iOS `arm64e` y la suite integrada pasaron:
**311/311** comprobaciones, con ocho exclusiones declaradas. El fixture
ejecuta la rotación y el teardown reales con candidatos válidos, búsquedas
fallidas, una excepción de lectura, cancelaciones fallidas y cuarentena.
Comprueba propiedad y solicitudes de cancelación; no observa la terminación
física de los hilos ni una instalación de puerto en un iPhone.

### Décima revisión: adquisición inicial y guardia de excepciones

La rama `experiment/eagle-initial-owner` protege la ventana inicial de
RemoteCall fuera de iOS 16. Después de crear los puertos, un bloque acotado
captura excepciones nativas antes de publicar los recursos en la sesión.
Solicita liberar el derecho local de `threadSelf` si existe, cancelar el
dummy cuya creación se confirmó y destruir ambos puertos locales. Si la
cancelación falla, conserva el handle pendiente para que el teardown vuelva
a intentarla. Los retornos ordinarios mantienen su limpieza previa y las
lecturas de dirección del hilo propio se omiten cuando su puerto es nulo.

En ambas rutas de inicialización se registra el intento de cambiar
`task_exc_guard` antes de llamar al helper. Si la inicialización falla
después, el teardown contamina la reserva nativa: una escritura pudo haber
ocurrido aunque la función devolviera fallo o lanzara una excepción. Esta
política es conservadora y puede bloquear otra operación hasta reiniciar la
app incluso si el helper falló antes de escribir. No es un recibo ni restaura
el valor anterior. La ruta iOS 16 todavía necesita limpieza acotada de sus
recursos locales ante excepciones; una sesión que sí termina de inicializar
también deja pendiente la restauración verificada de `task_exc_guard`.

El build Release sin firma para iOS `arm64e` y la suite integrada pasaron:
**312/312** comprobaciones, con ocho exclusiones declaradas. Un fixture
ejecuta el bloque nativo real con 15 casos de éxito, retorno fallido y
excepción; otro ejecuta el teardown real y comprueba que el intento de
modificar el guard contamina la reserva tras fallar la inicialización.
Los mocks acreditan las solicitudes de limpieza y el estado de la reserva,
no el efecto ni la restauración en un dispositivo físico.

### Undécima revisión: adquisición inicial de iOS 16

La rama `experiment/eagle-ios16-initial-owner` aplica el límite de propiedad
también a la inicialización de iOS 16. Desde el intento de modificar
`task_exc_guard` hasta publicar los puertos y el hilo dummy en la sesión,
un `@try/@catch` acotado solicita liberar el puerto local de `threadSelf`,
cancelar el dummy confirmado y destruir los dos puertos locales si una
lectura nativa lanza una excepción. Una cancelación fallida conserva el
handle pendiente para el teardown. Los retornos normales después de crear
el dummy usan el mismo seguimiento. Las lecturas de direcciones de puerto,
`tro` y `ctid` se evitan cuando su origen es nulo.

El bloque termina antes de crear `threadList`: una excepción posterior ya
pertenece a la sesión y debe limpiarse por su teardown, sin destruir dos
veces los recursos locales. El indicador compartido de `task_exc_guard`
mantiene en cuarentena toda inicialización fallida posterior a su intento.
Esto no acredita restauración del flag, salida física del dummy ni retirada
de handlers. El teardown normal de iOS 16 todavía requiere una política de
vida comprobada para el dummy; la rama sigue aislada y dependiente de
DarkSword.

El build Release sin firma para iOS `arm64e` y la suite integrada pasaron:
**313/313** comprobaciones, con ocho exclusiones declaradas. El fixture
ejecuta el bloque nativo de adquisición de iOS 16 en 25 casos de éxito,
retorno fallido y excepción; el de las demás versiones y la prueba de
restauración iOS 16 también pasaron. Los mocks verifican solicitudes de
limpieza y ausencia de publicación parcial, no terminación de hilos ni
restauración en un iPhone.

El recibo de `task_exc_guard` permanece como investigación aparte. Su
escritura heredada reescribe un bloque de 32 bytes sin devolver un resultado
comprobable; una restauración necesitaría identidad estable de la tarea,
lectura y escritura con resultado, comparación del valor aplicado y prueba
de que el hilo y los handlers ya terminaron. No se añadió una restauración
automática sobre esas condiciones todavía inciertas.

### Duodécima revisión: restauración del hilo original

En `experiment/eagle-native-session-stability`, ambas rutas de inicialización
comprueban el resultado de `restoreTrojanThreadWithState:` antes de sustituir
`_trojanThreadAddr` por la dirección del hilo auxiliar. Antes se ignoraba ese
resultado: un timeout o fallo al responder podía dejar el hilo original
detenido y aun así continuar hasta publicar una sesión correcta. Ahora se
marca la sesión como no saludable, se ejecuta el teardown con la dirección
original todavía disponible y se rechaza la inicialización. El teardown
puede intentar una restauración de último recurso, pero conserva la reserva
nativa y los puertos si no puede demostrar una salida limpia.

La auditoría detectó otro riesgo separado: `ds_kwrite32` lee y vuelve a
escribir un bloque de 32 bytes con una lectura que no informa errores. Si
falla, la escritura puede incluir bytes vecinos indeterminados. Una futura
ruta de escritura comprobada necesita una lectura completa, comparación
del valor esperado y verificación bajo el mismo mutex; incluso entonces
queda la carrera con otros cambios del kernel en ese bloque. No se cambió
esa primitiva heredada ni se automatizó la restauración de `task_exc_guard`
en esta revisión.

### Decimotercera revisión: escritura comprobada del guard

La rama `experiment/eagle-guard-checked-write` incorpora una operación
específica para `task_exc_guard`. La lectura inicial de cuatro bytes informa
si falla. Cuando los bits ya tienen el valor requerido, se evita la escritura.
Cuando deben cambiar, la operación adquiere una sola vez el mutex KRW,
selecciona el destino, exige una lectura completa de 32 bytes, compara el
campo con el valor esperado, modifica sus cuatro bytes y verifica una lectura
exacta del resultado. Si la lectura previa falla o es corta, no escribe el
bloque. Un fallo posterior conserva la cuarentena del motor porque la
escritura pudo haber ocurrido aunque el transporte informe error.

La operación todavía usa la primitiva de escritura de 32 bytes que ofrece
DarkSword. El mutex evita interferencia entre operaciones KRW de Eagle, pero
no impide que el kernel cambie campos vecinos entre la lectura y la escritura.
Por eso esta revisión reduce una corrupción posible por datos sin inicializar
sin afirmar que la escritura es atómica o que el guard vuelve a su estado
original. Las otras llamadas heredadas a `ds_kwrite32` siguen pendientes de
auditoría individual; cambiar su contrato global sin revisar cada uso podría
introducir regresiones.

Compiló `Eagle` Release para iOS `arm64e` sin firma. Pasaron
`verify_darksword_checked_write.py`, los dos verificadores de adquisición
inicial de RemoteCall, `verify_darksword_checked_read.py`,
`verify_eagle_log_files.py`, `verify_eagle_native_names.py` y
`verify_eagle_engine_native_boundary.py`. La prueba de escritura inyecta
fallos de selección, lectura, escritura y verificación en sockets simulados,
además de comprobar el caso sin escritura y el mutex con dos hilos. No
ejecuta DarkSword ni lee el kernel de un dispositivo.

### Decimocuarta revisión: recuperación y memoria temporal de iOS 16

En `experiment/eagle-native-clean-teardown`, una respuesta fallida al intentar
restaurar el hilo original tras un trap inesperado conserva
`_originalThreadNeedsRestore`. El teardown aún puede intentar recuperarlo y
mantiene la sesión en cuarentena si no prueba una salida segura. Antes se
borraba la marca incluso cuando `statereply` fallaba.

La preparación de memoria remota en iOS 16 también comprueba ahora que
`memset` devuelva la dirección esperada y que no queden indicadores de timeout,
error de transporte o sesión no saludable antes de publicar éxito. El respaldo
en memoria de pila conserva su comprobación de escritura y omite el `memset`
remoto. Un resultado incierto rechaza la inicialización y solicita teardown.

La cancelación de los hilos dummy en el cierre normal de otras versiones
permanece sin cambio. [Apple documenta que `pthread_cancel` solicita la
cancelación de forma asíncrona](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man3/pthread_cancel.3.html);
su resultado no demuestra que el hilo haya terminado. Liberar puertos según ese
resultado requeriría un recibo de salida y de retirada de handlers. La ruta
actual necesita trazas físicas antes de ajustar esa política sin restringir
sesiones previamente funcionales.

El build Release sin firma para iOS `arm64e` pasó. Dos fixtures ejecutan los
bloques nativos modificados: cuatro casos de trap inesperado y doce de
preparación de memoria. También pasaron los verificadores de adquisición y
restauración de RemoteCall, cierre idempotente, nombres nativos y límite de
dependencias DarkSword. Estas comprobaciones simulan respuestas y errores;
no demuestran recuperación de hilos ni escritura de memoria en un iPhone.
