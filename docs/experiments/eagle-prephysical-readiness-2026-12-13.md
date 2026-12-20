# Eagle antes de pruebas físicas: estado y trabajo restante

Fecha: 13 de diciembre de 2026. Rama de trabajo
`integration/eagle-stability-2026-12-13`. Este documento registra qué falta
para que el siguiente paso sea probar en iPhone, sin reducir las funciones de
la comunidad ni confundir una vista previa con un efecto aplicado.

## Completado en código y comprobaciones locales

- La arquitectura experimental de Eagle es la base de la integración; la rama
  estable y las experimentales originales se conservan. Custom Media de Island
  y Dock, Card Theme Gallery y restauración de Passcode siguen presentes.
- ASLR pasa por la capacidad del motor elegido. El cambio de motor invalida la
  preparación anterior. Las rutas PAC tempranas rechazan resultados inválidos,
  las búsquedas de vnode rechazan centinelas y la resolución de offsets exige
  identidad de modelo/build válida.
- Medios propios limpian borradores en pasos acotados; Passcode comprueba las
  copias antes de restaurar; Card reconoce copias visibles solo por VFS. Los
  `.tendies` grandes ahora se extraen por bloques a archivos temporales con
  validación de tamaño y CRC antes de publicarlos.
- El [diagnóstico pasivo de iOS 26](ios26-passive-test-readiness-2026-12-13.md)
  muestra versión/build, etapa Prepare y banderas locales de offsets, sandbox,
  sesión remota, bloqueo y puerta del renderer sin iniciar RemoteCall. La sonda de hosts más
  activa del laboratorio anterior permanece aislada.
- La [matriz de rutas alternativas](eagle-alternative-access-routes-2026-12-13.md)
  separa acceso a contenedores, kernel y efectos SpringBoard. La galería de
  fondos ya puede intentar KAMUI en iOS 26.1+ como experimento con App Group
  efectivo, prueba de acceso y restauración selectiva. La firma habitual no
  declara ese grupo; no se anuncia Prepare universal ni efecto visible.
- La [recuperación KAMUI](eagle-kamui-crash-recovery-2026-12-13.md) intenta
  restaurar el caché del App Group al abrir Eagle tras un cierre abrupto y
  bloquea enlaces o respaldos desconocidos. El efecto en un iPhone firmado
  todavía requiere prueba física.

## Revisión del 14 de diciembre

- La exportación de apps reutiliza su buffer del binario en vez de conservar
  dos copias completas. Las páginas ausentes del fallback VM ya no exponen
  memoria no inicializada y una página cifrada que no se puede leer detiene la
  publicación. El [fixture thin/FAT](eagle-decrypt-valid-macho-output-2026-12-14.md)
  ejecuta el parser y la salida reales con archivos coherentes; la
  [protección FAT](eagle-decrypt-fat-guard-2026-12-14.md) rechaza recursión;
  el parser también descarta tablas de comandos malformadas. El
  [escritor](eagle-decrypt-write-safety-2026-12-14.md)
  comprueba el destino antes de truncarlo, con pruebas de symlink, hardlink,
  FIFO y errores de E/S. La app instalada no es la ruta de salida: se trabaja
  sobre la copia temporal de la exportación.
- El [staging privado de App Decrypt](eagle-decrypt-private-staging-2026-12-14.md)
  saca el bundle de trabajo y el IPA provisional de Documents compartido.
  Publica con renombrado exclusivo del ZIP completo; si cambia de volumen,
  copia a un oculto por bloques, comprueba longitud y SHA-256 y solo entonces
  muestra el nombre final. Rechaza una fuente FIFO o con enlaces duros.
  La limpieza automática privada comprueba el lease y el PID de su dueño antes
  de borrar un intento interrumpido; archivos antiguos sin lease y temporales
  en Documents quedan intactos. Si no hay bloqueo o `fsync` del lease, exporta
  sin limpieza automática. Falta probar exportación real y contenedores
  reubicados.
- El [mapeo VM](eagle-vm-shmem-port-2026-12-14.md) libera el derecho Mach
  transitorio después de crear la región local. Si la caché de `RemoteCall`
  está llena, [libera el mapeo rechazado](eagle-remotecall-cache-full-2026-12-14.md).
  El [cierre limpio](eagle-remotecall-cache-teardown-2026-12-14.md) libera los
  mapeos ya cacheados solo sin llamadas activas; una sesión en cuarentena
  conserva sus recursos. Un fallo al desmapear se registra, pero no se
  reintenta en esa instancia.
- La [caracterización PAC](eagle-pac-signstate-recovery-gate-2026-12-13.md)
  reproduce fallos de firma y de `threadsetstate` en código nativo; su puerta
  de producción termina `BLOCKED` intencionalmente. La preflight de
  `EXC_GUARD` y la retención del backup de kernelcache durante XPF siguen en
  ramas aisladas: una revisión independiente encontró handlers iOS 16 sin
  limpieza inmediata, y una ventana de cierre/carreras de archivos,
  respectivamente. No se promovieron esos cambios a la ruta comunitaria.
- La candidata inicial `experiment/eagle-decrypt-leased-cleanup` permaneció
  aislada por sustitución del lease y borrado por ruta. La revisión integrada
  usa comprobación de inode y operaciones relativas al directorio abierto;
  admite solo limpieza entre procesos cooperativos del staging privado. Un
  escritor con acceso a esa carpeta todavía puede falsificar un lease, como
  registra el fixture, y también podría borrar directamente el trabajo.
- Tras integrar el staging privado, `verify_release_suite.py` terminó
  **335/335** con ocho exclusiones declaradas. La compilación iOS Release
  arm64e sin firma terminó con código 0. Estas pruebas no ejecutaron Eagle ni
  sus efectos en un iPhone físico.
- Las respuestas JSON de likes/presencia usan el lector acotado existente.
  El [lector de descargas](eagle-bounded-download-cancellation-2026-12-14.md)
  ahora cancela la tarea cuando la longitud anunciada o los bytes recibidos
  superan el máximo del consumidor, en lugar de esperar al archivo completo.
  La prueba de red local cubre GET/POST, exceso anunciado o por chunks,
  cancelación activa e inmediata. La suite sobre estos cambios dio **334/335**:
  el único fallo era el fixture de Card, que omitía la nueva dependencia de
  likes; tras corregir su lista de fuentes pasó la repetición **1/1**.
- La revisión independiente vetó tres candidatos nativos aislados. El cambio
  PAC liberaba de nuevo un derecho que `thread_terminate` ya consume. El
  preflight/aborto de `EXC_GUARD` podía poner en cuarentena iOS 16 tras una
  lectura transitoria sin probar restauración del handler. El recibo de
  kernelcache mejoró la importación manual, pero la captura automática aún
  reduce un park incierto a `Bool` y borra el backup antes de validar XPF;
  el vnode tampoco tiene restauración leída de vuelta. Ninguno se integró.

## Estabilidad integrada después de esa revisión

- [PosterBoard](eagle-posterboard-language-selector-2026-12-14.md) comprueba
  `setLanguage:` antes de invocar la clase privada. El fixture confirma que
  ejecuta el caso de selector ausente y devuelve fallo sin cerrar Eagle.
- Los [catálogos de fuentes](font-catalog-bounded-2026-12-14.md), las
  [vistas previas y paquetes Island](../remote-media-early-cap-2026-12-14.md),
  y los [binarios de fuentes y temas de iconos](remaining-file-download-limits-2026-12-14.md)
  cancelan descargas explícitas al superar sus límites de 2, 40, 34 o 64 MiB,
  según la ruta. Los checks posteriores de HTTP, formato, tamaño y hash siguen
  presentes. La copia temporal del helper consume almacenamiento adicional
  acotado y un cierre abrupto puede dejar un temporal para el sistema.
- La [vista previa de videos propios](eagle-custom-media-preview-timeline-2026-12-14.md)
  comienza en el mismo primer fotograma válido que Import y Apply cuando el
  archivo tiene un hueco inicial. Carga metadatos antes de crear el bucle y
  cancela la preparación al cambiar de medio o cerrar la ventana. El fixture
  crea un video con ese hueco y un `AVPlayerLooper` real; no comprueba el
  resultado visual en un iPhone.
- [El arranque](eagle-document-picker-swizzle-guard-2026-12-14.md) omite el
  intercambio de métodos del selector de archivos si falta cualquiera de los
  dos métodos, en vez de cerrar la app. Cuando existen, el intercambio sigue
  siendo el mismo. El uso real del selector en otra versión requiere prueba.
- La [pantalla Prepare](eagle-prepare-view-busy-gate-2026-12-14.md) espera
  mientras VFS, archivos o RemoteCall trabajan antes de llamar a
  `offsets_init()`. El fixture ejecuta los métodos reales de la vista en
  configuración normal y sin RemoteCall. No cambia las matrices ni el motor.

Estas mejoras pasaron sus pruebas enfocadas, builds Release arm64e sin firma
en ramas aisladas y revisión independiente antes de integrarse. El build
Release arm64e sin firma de la combinación final terminó con código 0. La suite
completa dio **338/339** con ocho exclusiones declaradas; el único fallo era el
fixture del logger, que aún esperaba el `!` eliminado del arranque. Tras
actualizar solo esa proyección, pasó la repetición **1/1**. Ninguna de estas
pruebas demuestra Apply o Restore en iOS 26; no se generó IPA.

La [captura automática de kernelcache](eagle-kcache-capture-byte-cap-2026-12-14.md)
ya limita la copia a 1 GiB, como la importación manual. Solo aparca el cache
activo después de copiar, sincronizar y reconocer el staging; un exceso o
fallo de copia lo deja en su ruta. El fixture real de publicación cubre ambas
fronteras y un revisor comprobó el cambio de orden. Esto no arregla la
retención de vnodes, la reversión de un park incierto ni el backup anterior a
XPF.

El [inventario de ocho llamadores PAC](eagle-pac-eight-callsite-obligations-2026-12-14.md)
identifica registros/pila cambiados y excepciones Mach pendientes antes de
firmar PC/LR. Un recibo del helper aislado distingue ahora derecho de hilo
consumido y parada verificada; otro candidato anterior liberaba el mismo
derecho dos veces. El candidato de `EXC_GUARD` también sigue aislado: la
revisión inicial encontró una comprobación de rango de 32 bytes incompleta y
un fixture que no reproducía los solapamientos del layout moderno. La rama
`experiment/eagle-guard-span-receipt` corrigió ambos y pasó la revisión
independiente como laboratorio. Aún no posee los recibos durante toda la vida
de `RemoteCall`, ni cubre sus rutas de inyección y limpieza. Ninguno de estos
recibos se conectó a producción ni abrió efectos en iOS 26.
La revisión del constructor de plan también encontró que la rama A10 de iOS
18.4–18.5 cambia el offset del código de guard sin actualizar sus offsets de
reason/type; el candidato lo rechaza, y esa tupla necesita verificación de
layout antes de conectar el recibo.

Con el límite de captura y la limpieza privada de App Decrypt integrados, la
suite completa terminó **340/340** con ocho exclusiones declaradas; incluye
exportación, captura/publicación de kernelcache, Passcode, medios, galerías y
los verificadores de simulador. La combinación compiló para iOS Release
`arm64e` sin firma y `file` confirmó el ejecutable Mach-O `arm64e`. No se
generó IPA ni se ejecutó Prepare, Apply o Restore en un iPhone durante esta
ronda.

La [auditoría de sesión nativa](eagle-native-backend-session-boundary-2026-12-14.md)
localizó 381 referencias `ds_*` fuera del adaptador y la ausencia de cierre
verificable del KRW global; no se añadió una interfaz cosmética. La
[auditoría de vnode y descarga](eagle-kcache-vnode-abi-and-alternative-2026-12-14.md)
documenta que retener ambos vnodes requiere identidad, ABI y referencias
comprobadas por build. El
[preflight de archivo integrado](eagle-kcache-resolve-file-gate-2026-12-14.md)
rechaza archivos no regulares antes de XPF y evita tratar un enlace colgante
como ruta ausente. En esa revisión, la descarga directa de `libgrabkernel2`
podía dejar un archivo parcial y no acotaba el pico de memoria;
Eagle tampoco coteja el IMG4 con la build antes de persistir offsets. En
`experiment/eagle-pac-disposable-exception`, un fixture ejecutó
`exc.m` en procesos macOS descartables y verificó mensaje, respuesta única y
reanudación con fallos PC/LR inyectados; no ejecutó firma PAC iOS ni
SpringBoard. Son resultados de laboratorio, no apertura de compatibilidad.

La integración posterior reserva una sola operación de kernelcache y offsets
nativos entre Prepare, VFS, sandbox, descarga, importación, borrado y resolución
XPF. El laboratorio A18 consume su intento único solo después de la admisión
de ruta y lease nativo. El editor manual de offsets comprueba conflictos y la
lectura posterior antes de confirmar cambios. La limpieza privada de App
Decrypt tiene presupuesto de tiempo y entradas y se ejecuta fuera de la
exportación. La [matriz `EXC_GUARD`](eagle-guard-offset-matrix-2026-12-14.md)
detectó una tupla A10 iOS 18.4–18.5 inconsistente; el recibo experimental la
rechaza mientras se verifica su layout. No se modificaron las matrices
públicas de compatibilidad ni se conectó el candidato de recibo al motor.

En el commit integrado `18ef28a3`, `verify_release_suite.py` terminó
**343/343** con ocho exclusiones explícitas para el runner, un helper y
comprobaciones que requieren artefactos o simulador dedicado. Compilaron las
variantes Release iOS sin firma normal y privada `EAGLE_A18_PREPARE_LAB`; `file`
identificó ambos ejecutables como Mach-O `arm64e`. Esta evidencia valida código
y construcción, no Prepare, Apply, Restore ni compatibilidad de efectos en un
iPhone físico. No se generó un IPA en esta ronda.

La [captura de kernelcache ligada al motor](eagle-kcache-engine-capability-2026-12-14.md)
mantiene la implementación DarkSword y exige una capacidad seleccionada y una
reserva vigente en sus tres puntos de uso. Un motor sin esa capacidad falla
antes de tocar el kernelcache. El inventario directo baja a 378 llamadas
`ds_*` fuera del adaptador en 13 archivos; el contexto KRW global y
RemoteCall aún impiden la independencia total.

La [resolución sin descarga implícita](eagle-kcache-no-implicit-download-2026-12-14.md)
falla antes de XPF si desaparece el kernelcache publicado. La biblioteca
`libgrabkernel2` quedó sin llamadores y se retiró del enlace y del bundle;
`libxpf` permanece. Un build limpio normal y otro privado A18 pasaron en la
rama aislada; el verificador del Eagle.app confirmó la ausencia de la
biblioteca y de su `LC_LOAD_DYLIB`. Esto no elimina la ventana entre el
preflight y la apertura de XPF por pathname.

En `44d0f2f6`, la suite completa terminó **345/345**, con las ocho exclusiones
de runner, helper y artefactos/simulador dedicados. Las dos variantes Release
iOS sin firma se construyeron desde fuentes idénticas en la rama aislada con
DerivedData limpio; `file` confirmó Mach-O `arm64e` y
`verify_no_grabkernel_dependency.py --app` confirmó el enlace de `libxpf` y la
ausencia de `libgrabkernel2` en ambos productos. La inspección independiente
del árbol integrado no encontró una regresión bloqueante nueva. Estas pruebas
no ejecutaron Prepare, captura, Apply ni Restore en hardware real; no se creó
un IPA nuevo.

En `8fb5df7c`, la [limpieza de borradores multimedia](eagle-media-orphan-pruning-2026-12-13.md)
limita a 256 las entradas temporales examinadas por pasada y mantiene el
máximo de ocho borrados, la fuente Photos y la sesión activa. La
[preasignación de pila PAC](eagle-pac-preallocate-stack-2026-12-14.md) evita
crear un hilo Mach cuando falta memoria y libera la pila si falla su creación;
no altera la ruta de éxito. La suite completa volvió a pasar **345/345**, con
ocho exclusiones. Los fuentes coinciden con los de las compilaciones Release
normal y privada A18 sin firma, ambas Mach-O `arm64e`. Dos verificadores
adicionales, Island Pulse y Dock Aura, pasaron en un simulador QA iOS 26.5;
probaron capas UIKit locales, no efectos en SpringBoard.

El [laboratorio de instantánea XPF](eagle-xpf-fd-snapshot-lab-2026-12-14.md)
probó clonación desde un descriptor validado ante sustitución del pathname y
fallos de clonación. No cambia producción: faltan prueba de `fclonefileat` en
iPhone, limpieza recuperable y política de fallo sin excluir dispositivos. El
postcheck de FD `experiment/eagle-xpf-fd-postcheck` también permanece aislado
porque XPF analiza el archivo antes de comparar identidades. El candidato
`experiment/eagle-pac-gadget-scan-bounds` evita una lectura local fuera del
mapeo en un fixture, pero cambia una lectura crítica por Mach VM y requiere
comprobar en un iPhone `arm64e` que conserva el gadget. Ninguno abre funciones
de iOS 26 ni sustituye la prueba física de Prepare, Apply y Restore.

El commit `d870f52b` sustituyó los dos parsers independientes de offsets de
MobileGestalt por un [lector acotado y compartido](eagle-mobilegestalt-cache-offset-safety-2026-12-14.md).
Una clave o sección ausente deshabilita los dos controles que escriben
`CacheData` en vez de usar un offset accidental; OTA usa el mismo lector.
Pasaron los fixtures de parser, MobileGestalt y OTA. El commit `7700564e`
[reserva el puerto PAC](eagle-pac-preallocate-exception-port-2026-12-14.md)
antes de crear el hilo auxiliar y evita crear un hilo si falla esa reserva.
El commit `4cb4bb97` [rechaza un respaldo de kernelcache varado](eagle-kcache-stranded-backup-gate-2026-12-14.md)
antes de que la captura automática pueda publicarse y borrarlo. Los tests
dirigidos de PAC, publicación e importación manual pasaron. Estas tres
correcciones conservan las matrices y no constituyen una transacción nativa
completa.
En esa base, ambas variantes Release iOS sin firma compilaron como Mach-O
`arm64e` y `verify_release_suite.py` pasó **346/346**, con ocho exclusiones
explícitas; los dos bundles conservaron `libxpf` y excluyeron
`libgrabkernel2`. El resultado no incluye ejecución en dispositivo físico.

Después de esa base, `519f91e2` añadió un
[recibo de propiedad del respaldo](eagle-kcache-backup-ownership-receipt-2026-12-14.md):
una captura sin archivo activo no borra un `.eagle-previous` creado durante la
publicación. `af491ec8` [consume el derecho de envío insertado](eagle-pac-exception-send-right-2026-12-14.md)
al destruir el puerto PAC; una prueba con puertos Mach locales distinguió el
derecho muerto que dejaba `srdelta=0` de la limpieza con `-1`.
`80a94f19` limpia cuatro [direcciones de validación heredadas](eagle-darksword-validation-reset-2026-12-14.md)
al comenzar `ds_run()`, y `cd53b281`
[rechaza una identidad de proceso/tarea ausente](eagle-darksword-identity-failure-2026-12-14.md)
en ambas rutas de `pe()`. Sus fixtures ejecutan los cuerpos reales y pasaron
los fallos de asignación, las identidades parciales y las rutas válidas.
Siguen vivas otras cachés de proceso/tarea y los sockets KRW; estos cortes no
prueban identidad fresca, retiro del motor ni Prepare en iPhone.

`a94ef10b` reinicia las [cinco cachés de búsqueda de proceso/tarea](eagle-native-process-cache-reset-2026-12-14.md)
al comenzar otro Prepare. El fixture usa dos generaciones de listas; no
demuestra que el acceso KRW persistente no pueda redescubrir un objeto viejo.
`f9a89c8a` consume el derecho de envío insertado en los
[36 puntos de limpieza de puertos de RemoteCall](eagle-remote-exception-send-rights-2026-12-14.md).
La prueba con Mach local y los fixtures de adquisición normal e iOS 16 pasan;
el hash nativo revisado se actualizó para ese archivo exacto. La limpieza
todavía ignora fallos de `mach_port_destruct` y no posee un recibo completo
para handlers e hilos remotos.

En la verificación final, la suite ejecutó 350 comprobaciones: **347 pasaron
en la primera corrida** y tres verificadores históricos detectaron que sus
fixtures o fijaciones de fuente necesitaban reflejar el nuevo reset nativo.
`2dce57d7` actualizó el fixture de asignación; `33c52786` mantuvo la puerta
de dependencias en 378 referencias `ds_*` y fijó tanto el corte histórico de
logs como el nuevo código revisado. El reintento formal de esos tres
verificadores pasó **3/3**: el conjunto terminó **350/350**, con ocho
exclusiones explícitas. Tras el último cambio nativo compilaron de nuevo las
variantes Release iOS sin firma normal y privada A18; ambos ejecutables son
Mach-O `arm64e`, incluyen `libxpf` y no enlazan ni incluyen
`libgrabkernel2`. Esto no acredita Prepare ni efectos en SpringBoard.

La rama aislada `experiment/eagle-guard-real-layout-fixture` ejercitó el
candidato de recibos `EXC_GUARD` contra 128 layouts extraídos de `offsets.m`.
Los cuatro perfiles A10 de iOS 18.4/18.5 con geometría no contigua se
rechazaron sin escribir en ese laboratorio. La ruta de producción no cambió:
siguen faltando el dueño de sesión y los recibos de las inyecciones, limpiezas
y CPU iOS 16. El laboratorio no demuestra el layout real de un iPhone.

## Ronda integrada del 14 de diciembre: medios, fallos tempranos y diagnóstico

`b5121370` reutilizó el copiador acotado de Eagle para los videos elegidos en
PhotosPicker. La copia se limita al tamaño validado y a 120 MiB, no sigue
symlinks y no reemplaza un destino ocupado. El fixture real cubre éxito,
exceso, enlace y colisión. `20dda9a9` añadió una [instantánea privada para
fotos y GIF](eagle-media-photo-import-snapshot-2026-12-14.md): ImageIO y los
bytes GIF guardados leen el mismo archivo acotado, aunque el origen cambie.
La copia temporal añade hasta 24 MiB por importación activa; GIF mantiene su
límite de 12 MiB. Los temporales de una sesión anterior se podan en pasos
acotados.

`6906b0d5` añadió un [preflight de rutas de kernelcache](eagle-kcache-capture-preflight-2026-12-14.md)
antes de redirigir el vnode. Evita una copia de hasta 1 GiB en estados ya
bloqueados; la comprobación final antes de publicar permanece. `e389cc6d`
añadió una [puerta de offsets cero para `EXC_GUARD`](eagle-guard-offset-preflight-2026-12-14.md)
antes de cualquier lectura o escritura nativa. Los fixtures ejecutan los
cuerpos reales, pero no acreditan offsets incorrectos no nulos ni restauración
de un handler. Una revisión independiente no encontró regresiones bloqueantes
en estos cortes.

`311ebb80` y `0b044c9c` [serializaron la captura y la salida del logger](eagle-logger-output-lock-2026-12-14.md).
Dos cierres simultáneos no pueden cerrar el pipe de una captura nueva. El
logger duplica el descriptor original antes de emitir y escribe fuera del
bloqueo del archivo, así que un pipe lleno no detiene cierre ni recaptura.
El fixture real cubre esos dos casos, un callback pendiente y la persistencia
síncrona al archivo. La revisión independiente aprobó el corte estrecho.

En el código final, `verify_release_suite.py` pasó **352/352** con ocho
exclusiones declaradas. Compilaron las variantes Release iOS sin firma normal
y privada `EAGLE_A18_PREPARE_LAB`; ambos ejecutables son Mach-O `arm64e`,
incluyen `libxpf` y no incluyen `libgrabkernel2`. La matriz de Prepare pasó
**50/50**. No se creó IPA ni se ejecutaron Prepare, Apply o Restore en iPhone.
La caracterización de cierre PAC permanece en la rama aislada
`experiment/eagle-pac-cleanup-receipt-2026-12-14` (`2c32a799`): un cierre
incierto aún puede devolverse como firma válida. La corrección del descriptor
no resuelve el aislamiento de actor: la captura de kernelcache corre en
segundo plano y Xcode advierte llamadas al logger del actor principal. Mover
esas llamadas sin perder la escritura inmediata exige separar un sink de
archivo seguro de la presentación UI.

## Ronda de importaciones y limpieza temporal

La importación de videos de fondos usa la copia acotada existente hasta
512 MiB. La poda de borradores examina como máximo 256 entradas y elimina
como máximo ocho archivos propios por directorio e importación; conserva la
fuente seleccionada, los borradores de la sesión activa y los archivos ajenos.
Rechaza un directorio raíz que sea un enlace. En carpetas con muchas entradas
ajenas delante, algunos borradores antiguos pueden permanecer para la limpieza
del sistema; la ruta heredada `UUID.mov` conserva un nombre ambiguo.

Las fuentes importadas comparten el límite de 64 MiB que ya tenía Apply. Su
copia comprueba enlaces y destinos ocupados antes de guardarse; la vista de
biblioteca lee con el mismo límite. El selector solicita acceso al archivo
escogido y conserva las copias y preferencias anteriores que son archivos
regulares dentro de la biblioteca.

Composer toma instantáneas privadas de fotos y videos, hasta 512 MiB por
archivo, antes del análisis. ImageIO comprueba los metadatos de la foto y
decodifica una miniatura orientada de hasta 4096 píxeles; acepta hasta 32768
píxeles por lado y 256 millones en total. La prueba incluye un panorama de
20000 píxeles, videos que crecen durante la copia, archivos malformados,
colisiones y cancelación. Las tres rutas de medios temporales —Custom Media,
fondos y Composer— guardan la identidad del archivo creado y solo intentan
borrarlo al terminar si esa identidad sigue en su ruta. El copiador común
hace lo mismo al cancelar una descarga o copia; una prueba en vuelo sustituyó
el destino y comprobó que el archivo sustituto sobrevivió.

Estos límites acotan bytes comprimidos y tamaño de la miniatura; no son una
medición absoluta del pico de memoria interno de ImageIO o AVFoundation.
La comprobación de identidad seguida del borrado aún tiene una ventana ante
una sustitución simultánea; las rutas privadas aleatorias reducen su alcance.
`EagleComposerVideo.bestFrame` conserva la extracción asíncrona existente sin
una compuerta de cancelación exactamente una vez. PhotosPicker, los efectos
aplicados y Restore todavía necesitan prueba en un iPhone real.

Con los cinco commits integrados hasta `42759bc1`,
`verify_release_suite.py` terminó **354/354** con ocho exclusiones declaradas.
`verify_prepare_matrices.sh` pasó **50/50**. Compilaron las variantes Release
iOS sin firma normal y privada `EAGLE_A18_PREPARE_LAB`; `file` identificó los
dos ejecutables como Mach-O `arm64e`. El verificador de los dos bundles
confirmó que incluyen `libxpf` y no enlazan ni incluyen `libgrabkernel2`.
La revisión independiente del conjunto no halló un bloqueo nuevo. Xcode aún
advierte llamadas al logger del actor principal desde la captura de
kernelcache, y el laboratorio muestra una advertencia por una variable sin
uso. Son trabajos separados de esta ronda. No se creó IPA ni se verificaron
Prepare, Apply o Restore en un dispositivo físico.

## Ronda siguiente: Composer y publicación de medios

Los [temporales de Composer](eagle-composer-orphan-pruning-2026-12-14.md)
tienen nombres con sesión y se podan en lotes de hasta 256 entradas examinadas
y ocho borrados. La poda conserva el archivo elegido en Photos, los temporales
de la sesión activa, enlaces y archivos ajenos. Los nombres antiguos sin
identidad de sesión permanecen para la limpieza del sistema.

La [biblioteca de Custom Media](eagle-custom-media-store-bounded-publication-2026-12-14.md)
limita a 120 MiB su segunda copia de un video antes de publicarlo. Fotos, GIF
y miniaturas se escriben con un descriptor exclusivo y una identidad tomada
antes del primer byte. Una prueba hizo crecer la fuente durante la copia y
confirmó que el índice previo permaneció y se retiró el staging parcial.
Otra prueba limitó una escritura a dos bytes y confirmó que el escritor
retiró ese archivo parcial.

La [limpieza de paquetes de fotogramas](eagle-custom-media-frame-cleanup-2026-12-14.md)
revisa por descriptor el directorio y hasta 17 archivos PNG directos antes de
borrarlos. Ya no elimina directorios recursivamente por su ruta. Un fallo al
escribir un PNG parcial retira solo el archivo del que conserva identidad; un
paquete con contenido desconocido queda intacto. Los nombres heredados
ambiguos tampoco se podan automáticamente.

La [extracción de video de Composer](eagle-composer-frame-cancel-2026-12-14.md)
conecta la cancelación de la tarea al generador, resuelve su continuación una
sola vez, ignora callbacks repetidos o tardíos y libera el lote aun si el
generador retiene un callback. El fixture cubre 64 carreras entre respuesta y
cancelación. La ronda posterior añade un plazo a la ausencia de callbacks;
el comportamiento real de PhotosPicker y AVFoundation requiere prueba física.

Los borrados de archivos por identidad todavía tienen una ventana POSIX entre
comprobar la identidad y borrar. Se usan rutas privadas aleatorias y la
limpieza se detiene si la propiedad no está clara. Una carpeta con más de
256 entradas ajenas delante puede conservar huérfanos hasta que el sistema
limpie `tmp`.

La primera pasada de `verify_release_suite.py` obtuvo **355/356**: el
verificador modular no incluía el nuevo `EagleComposerFrameBatch.swift` en su
registro explícito de fuentes, aunque Xcode sí lo compilaba. Tras añadirlo,
la compilación modular aislada pasó en Debug y Release, y una segunda pasada
completa terminó **356/356**, con ocho exclusiones declaradas. La matriz de
Prepare pasó **50/50**. Compilaron las variantes Release iOS sin firma normal
y privada `EAGLE_A18_PREPARE_LAB`; `file` identificó ambas como Mach-O
`arm64e`, y el verificador de bundles confirmó `libxpf` sin dependencia de
`libgrabkernel2`. Una revisión independiente no encontró un bloqueo nuevo
en esta combinación. Permanecen las advertencias previas del logger sobre
aislamiento de actor, sin cambio de comportamiento verificado. No se creó IPA
ni se ejecutaron Prepare, Apply o Restore en un iPhone durante esa ronda.

## Ronda de vistas previas y plazos

El explorador de archivos decodifica las imágenes para vista previa mediante
ImageIO. Rechaza entradas mayores de 8 MiB o imágenes fuente por encima de
64 Mi píxeles y genera una miniatura de hasta 2048 píxeles por lado. El archivo
original sigue intacto. Un fixture comprimió un PNG de 3200 × 1800 y comprobó
que la miniatura real era menor; también comprobó entradas corruptas y límites.

La poda de medios importados elimina solo un archivo directo que sigue siendo
regular, de enlace único y con la identidad observada. Evita el borrado
recursivo si otro elemento ocupa el mismo nombre. Un fixture conservó un
directorio con contenido, un hardlink, un recurso activo y un nombre sustituido.
Todavía hay una ventana POSIX entre comprobar y hacer `unlink`.

El [plazo de extracción de Composer](eagle-composer-frame-timeout-2026-12-14.md)
cancela la solicitud después de 90 segundos si AVFoundation no entrega todas
las respuestas. Conserva los fotogramas válidos recibidos y resuelve la espera
una sola vez. La prueba incluyó silencio, respuestas parciales y 64 carreras.
El plazo comienza tras solicitar los fotogramas: no acota la carga de duración
previa ni un posible bloqueo síncrono dentro de la llamada de AVFoundation.

Card lee los PDF para vista previa como datos completos de hasta 16 MiB antes
de entregarlos a PDFKit. La lectura local usada por respaldo y restauración
también abre un descriptor sin seguir enlaces y controla el tamaño durante la
lectura; conserva el fallback VFS de la arquitectura actual. PDFKit todavía
analiza una miniatura en el actor principal; un PDF mayor de 16 MiB no tendrá
miniatura. La ruta de Apply ya imponía ese límite. Falta comprobar el
comportamiento con una tarjeta Wallet real.

La suite completa de esta revisión pasó **357/357**, con ocho exclusiones
declaradas. La matriz de Prepare pasó **50/50**. Compilaron las variantes
Release iOS sin firma normal y privada `EAGLE_A18_PREPARE_LAB`; ambos binarios
son Mach-O `arm64e`. Los dos bundles conservaron `libxpf` y no dependen de
`libgrabkernel2`. Persisten las advertencias previas de aislamiento del logger
y la variable sin uso en Laboratorio. Una revisión independiente aprobó los
cambios de Composer, medios, Card y vista previa de archivos. No se creó IPA
ni se verificaron Prepare, Apply o Restore en un iPhone en esta revisión.

## Ronda de estabilidad nativa sin ampliar admisión

La acción diferida «Panic!» guarda la generación de Prepare y la base de
kernel verificadas antes de esperar cinco segundos. Vuelve a comprobar ambas,
el estado listo y que no haya un nuevo Prepare antes de escribir. El fixture
ejecuta los métodos reales con un temporizador reducido: conserva la acción
estable y rechaza reemplazo de motor, pérdida de estado, cambio de base y
Prepare nuevo. No se ejecutó deliberadamente la escritura en hardware.

El [escaneo del gadget PAC](eagle-pac-gadget-scan-bounds-2026-12-14.md) usa
`vm_read_overwrite` para copiar solo memoria legible del propio task antes de
comparar instrucciones. Una prueba reprodujo `SIGBUS` del `memcmp` anterior al
cruzar una página protegida y confirmó rechazo limpio de ese candidato. La
lectura del segmento Swift mediante esa API y la firma PAC real siguen sin
probarse en iPhone; un fallo devuelve cero antes de iniciar el helper.

La [publicación de kernelcache](eagle-kernelcache-staging-identity-2026-12-14.md)
retira el staging fallido solo si su identidad aún coincide. El fallback de
vnode rechaza offsets ausentes para namecache, nombre y `fd_cdir`; la apertura
directa mantiene su ruta. Una revisión reprodujo que un sustituto válido podía
ocupar el nombre del staging antes de `renameatx_np` y ser publicado como si
fuera el descriptor comprobado. El
[recibo de publicación](eagle-kernelcache-publish-receipt-2026-12-14.md)
comprueba la identidad del nombre antes y después de apartar el archivo
anterior y del destino tras el renombrado. La captura conserva un
[recibo del backup aparcado](eagle-kcache-owned-backup-inode-2026-12-14.md),
espera a que termine XPF antes de descartarlo y detecta la sustitución del
nombre del backup en los puntos comprobados. Un rechazo después de apartar el anterior o
un cambio de inode se informa como recuperación necesaria. Las tres rutas de
captura muestran ese estado, limpian offsets guardados y protegen la copia en
la acción «Quitar kernelcache». Un backup persistente vuelve a producir el
aviso en el siguiente intento de captura. La importación manual conserva un
[recibo separado](eagle-kernelcache-import-backup-receipt-2026-12-14.md) y
verifica el backup antes y después del rollback o del descarte. Una
desaparición del activo entre observaciones detiene ambos recorridos y se
informa como incierta. `lstat`, `RENAME_SWAP` y `unlink` no forman una
transacción atómica.
No hay un diario durable que distinga al reiniciar un backup validado de uno
dejado por un cierre entre XPF y la comprobación final. Faltan referencias
verificadas para ambos vnodes y lectura posterior de `v_data` con restauración
confirmada.

El [diseño del diario de reinicio](eagle-kernelcache-restart-journal-design-2026-12-14.md)
documenta que `init_offsets()` ya abre XPF antes de la comprobación de offsets
guardados. El fixture de pathname reprodujo A→B→A: los `lstat` anterior y
posterior ven A, mientras la apertura intermedia lee B. El `libxpf` incluido
abre por pathname; un diario que solo guarde `dev` e `ino` no demostraría qué
imagen procesó XPF. Tampoco se verificó `fsync` de directorio en iPhone. Por
eso no se añadió un bloqueo de arranque que pudiera inmovilizar backups
validados, ni se declaró cerrada esa ventana.

La entrada heredada `clearkerncachedata()` conserva su símbolo, pero ahora
detiene toda limpieza si encuentra `.eagle-previous` o no puede inspeccionarlo.
El [fixture nativo](eagle-kcache-native-clear-guard-2026-12-14.md) ejecutó esa
función con backup regular, enlace simbólico, error de ruta y ausencia. No hay
llamadores directos actuales y el símbolo no apareció en el binario Release
revisado; el guard también protege una posible reutilización futura. La ruta
no participa en la reserva Swift y `lstat`→`unlink` sigue siendo una carrera.

`init_offsets()` ahora llama a `xpf_stop()` después de leer `t1sz_boot` cuando
XPF inicia correctamente. El fixture ejecutó dos apariciones de la función
real y observó inicio→lectura→cierre en cada una; la revisión comprobó que
`offsets_init()` no usa la sesión cerrada y que la resolución posterior inicia
la suya. La revisión posterior de
[inicio fallido](eagle-xpf-failed-start-cleanup-2026-12-14.md) fijó el binario
incluido y añadió `xpf_stop()` a las cuatro salidas de error de Eagle, después
de obtener el mensaje. El descriptor y mapeo globales se cierran; una posible
fuga del objeto `Fat` local en XPF no se puede resolver desde el llamador.
El pathname y la comprobación tardía del archivo siguen sin demostrar qué
bytes analizó XPF.
El [estudio de descriptor verificado](eagle-xpf-verified-fd-feasibility-2026-12-14.md)
describe una ruta de investigación sin reemplazar el dylib actual.

El diagnóstico de Prepare conserva el logger actual. Se comprobó que añadir
un segundo descriptor o un simple salto al actor principal divide o duplica
el historial. El siguiente corte exige un solo propietario de E/S para archivo
y UI, con pruebas de cierre, reapertura, orden y captura. Ninguna puerta de
iOS ni de dispositivo se amplió en esta ronda.

El [fixture de `EXC_GUARD`](eagle-guard-exception-fault-characterization-2026-12-14.md)
extrajo las funciones de producción y reprodujo éxito aparente tras escritura
fallida, pérdida de bits AST tras lectura fallida y limpieza incompleta. Su
resultado confirma un riesgo, no una reparación; por eso no se modificó esa
escritura nativa sin un recibo por hilo y CPU que abarque todos sus llamadores.

## Código que falta antes de poder decir «solo queda probar»

| Área | Entregable de ingeniería | Por qué no basta quitar el bloqueo |
| --- | --- | --- |
| PAC/RemoteCall | Conectar a Mach los recibos aislados de hilo/puerto/pila y opciones de thread con parada y vida verificables; firma completa antes de publicar PC/LR, recuperación o cuarentena en ocho llamadores. | Un fallo puede dejar un hilo de SpringBoard detenido; los recibos en `experiment/eagle-pac-state-transaction` aún no están conectados y la escritura nativa modifica bloques de 32 bytes. |
| `EXC_GUARD` | Recibo por hilo y CPU, escrituras y restauración con lectura posterior, resultado incierto propagado por inyección y limpieza, incluido iOS 16. | Las funciones actuales no verifican todas las escrituras y limpiezas. |
| Captura de kernelcache | Adquirir y liberar ambos vnodes con semántica verificada por build; una transacción que abarque redirect, copia, restauración, publicación, XPF y backup. | Un puntero de vnode sin referencia puede reciclarse; un `Bool` de escritura no demuestra reversión. |
| Diagnóstico de Prepare | Separar un sink síncrono de archivo de la presentación UI del actor principal y migrar captura y boot manifest a ese puente. | La captura corre fuera del actor principal; los avisos de Xcode persisten aunque el cierre del descriptor ya esté serializado. |
| Motor alternativo completo | Contexto nativo por backend para KRW/offsets, VFS, sandbox, vnode/APFS y RemoteCall; migrar consumidores globales y probar cierre/fallos. | Solo DarkSword está registrado; 378 llamadas `ds_*` fuera del adaptador mantienen servicios ligados al motor heredado. |
| Renderer iOS 26 | Definir host, geometría, formato y Restore por superficie y build. Mantener una ruta de laboratorio con PID, sesión, lectura posterior y cuarentena. | La inspección offline de iOS 26.5 no identifica el host de un iPhone con 26.0; la sonda previa usa inyección de hilo y no es pasiva. |

El [plan nativo detallado](eagle-native-recovery-to-physical-gate-2026-12-13.md)
separa PAC, `threadsetstate`, `EXC_GUARD`, iOS 16 y vnode en tareas con fixtures
propios. Completar esas piezas sin datos de un dispositivo exige conservar el
estado incierto y detener la operación, no inventar una restauración. La
retención correcta de ambos vnodes depende de funciones y offsets comprobados
para cada build; no existe hoy un backend `vnode_get`/`vnode_ref`/`vnode_put`.

## Integración del 14 de diciembre: XPF y laboratorios de recuperación

Las cuatro entradas directas de XPF en Eagle cierran ahora el estado parcial
cuando `xpf_start_with_kernel_path` falla. La revisión independiente, la
[auditoría de inicio fallido](eagle-xpf-failed-start-cleanup-2026-12-14.md),
los fixtures de fallo/reintento y el contrato del binario `arm64`/`arm64e`
pasaron. No se cambió el dylib. Quedan la posible fuga de `Fat *candidate`
dentro de XPF, su apertura por pathname y la falta de prueba en iPhone.

El [recibo `EXC_GUARD`](eagle-guard-final-readback-2026-12-14.md) pasó pruebas
con sanitizadores, layouts y recaptura de estados inciertos. Sigue siendo un
header experimental sin inclusión por el motor activo: faltan dueño de sesión
y propagación de fallo/restauración por todos los llamadores. El
[probe de instantánea](eagle-xpf-journal-path-audit-2026-12-14.md) comprobó en
macOS clonación desde FD, A→B→A, CoW, sincronización y limpieza, y compiló
para iPhoneOS arm64e. No se ejecutó en iPhone ni habilita aún el diario o un
cambio de XPF en Prepare.

En la rama de integración, `verify_release_suite.py` terminó **363/363** con
ocho exclusiones declaradas. La compilación Release iOS sin firma terminó con
éxito y `file` identificó el ejecutable como Mach-O `arm64e`. La inspección del
bundle confirmó que el probe y el header experimental no se empaquetaron,
que XPF permanece y que el descargador de kernelcache retirado no regresó.
No se generó IPA ni se ejecutó Apply/Restore en un iPhone durante esta ronda.

Después de esa suite se añadieron dos laboratorios, sin enlazarlos a la app.
El [fixture PAC descartable](eagle-pac-disposable-exception-2026-12-14.md)
ejecuta `exc.m` en macOS y conserva el mensaje/derecho send-once tras un fallo
local de respuesta, antes de reanudar una vez un hilo propio. El
[dueño `EXC_GUARD`](eagle-guard-session-owner-lab-2026-12-14.md) modela ocho
recibos por sesión para launchd en iOS 16, cuarentena y limpieza verificable;
requiere inicializar el conjunto a `{0}`. Ambos pasaron sus pruebas dirigidas,
incluidos sanitizadores y sintaxis arm64e para el segundo. No ejecutan
`signState`, `RemoteCall.m` ni handlers reales de iPhone.

El único cambio productivo posterior a la suite declara
`eagleKernelCachePath()` no aislada, pues solo construye la ruta del contenedor
para el worker de captura. La [revisión del diagnóstico](eagle-prepare-diagnostic-isolation-2026-12-14.md)
registra las 33 advertencias de aislamiento que quedan en Prepare, centradas
en logger y `syskcpath()`. Pasaron las pruebas dirigidas de ruta, manifest y
logger, y la combinación volvió a compilar Release iOS arm64e sin firma. La
suite completa **363/363** corresponde al commit anterior a estos tres
cambios; no se repitió porque los laboratorios no se empaquetan y el cambio
de ruta no modifica su cálculo.

## Revisión nativa posterior del 14 de diciembre

El [laboratorio PAC atómico](eagle-pac-atomic-exception-lab-2026-12-14.md)
reutiliza el candidato anterior y ensaya fallos de firma PC/LR sin publicar un
estado parcial ni consumir el derecho Mach de respuesta. Sigue sin ejecutar
`signState` o `remotepac` reales: los ocho llamadores necesitan una
continuación firmada y un recibo de excepción antes de cambiar el retorno
productivo de `void`.

En la [ruta iOS 16 de CPU AST](eagle-ios16-guard-cpu-observation-2026-12-14.md),
un fixture con la función real reprodujo que una escritura omitida podía
registrar `observed=0` y devolver `YES`. El retorno ahora refleja el bit de la
lectura posterior. Sus llamadores usan ese valor solo para el diagnóstico del
bucle de espera; no cambia la decisión de inyectar, responder o limpiar.
El hash fijado de `RemoteCall.m` se actualizó después de revisar exactamente
ese diff. La lectura nativa sigue sin error explícito ni recibo de Restore.

El [sink diagnóstico único de laboratorio](eagle-diagnostic-single-sink-lab-2026-12-14.md)
prueba escritura síncrona, orden, concurrencia, identidad de archivo y
cuarentena tras escritura parcial, `EINTR` repetido o recuento inválido. Queda
fuera de Eagle: faltan captura stdout/stderr, rotación, UI, `getbmhash` y
recuperación tras `close` ambiguo. Por tanto, no se declaran resueltas las
advertencias del logger productivo.

Sobre la combinación final, `verify_release_suite.py` terminó **368/368** con
ocho exclusiones explícitas; incluye los tres gates nuevos y los verificadores
de simulador. La compilación Release iOS sin firma terminó con código cero y
el ejecutable es Mach-O `arm64e`. No se generó IPA ni se observó Prepare,
Apply o Restore en hardware durante esta ronda. El motor alternativo completo,
el diario validado de kernelcache, los recibos nativos PAC/`EXC_GUARD` y el
renderer iOS 26 permanecen como puertas pendientes.

## Laboratorios y diagnóstico posteriores del 14 de diciembre

El [fixture de limpieza iOS 16](eagle-ios16-guard-clear-characterization-2026-12-14.md)
extrajo la función real de CPU AST y reprodujo escritura/lectura fallida y un
cambio de CPU durante la búsqueda del hilo. Un `YES` o un bit limpio en la CPU
consultada no demuestra que el estado del hilo original se restauró. El
resultado caracteriza el hueco; no conecta un nuevo recibo a RemoteCall.

El [diario de kernelcache](eagle-kcache-restart-journal-crash-lab-2026-12-14.md)
ensayó diez cortes con procesos descartables, identidad de archivo y limpieza
selectiva. Pasó la revisión como laboratorio aislado. Una modificación de
bytes dentro del mismo inode todavía puede parecer un candidato válido; por
ello no se conecta a Prepare ni al arranque hasta fijar la instantánea FD,
comprobar XPF y probar durabilidad y vnodes en iPhone.

El [logger de diagnósticos](eagle-diagnostic-reopen-identity-2026-12-14.md)
fija el inode que abre y rechaza un archivo regular sustituto tras cerrar la
captura. Un revisor reprodujo la truncación anterior en el logger productivo y
verificó el parche, la rotación y la recuperación inicial. `stopcapture()` no
tiene llamadores de producción hoy; la protección es defensiva. Los dos
escritores nativos conservan aperturas independientes que aún pueden adoptar
un sustituto. Tampoco está resuelto el cierre ambiguo ni el caso de reutilizar
un inode; la migración a un único dueño del log sigue pendiente.

Las pruebas locales de estos tres cambios no verifican Prepare, Apply ni
Restore en un dispositivo. No se generó un IPA.

En la rama integrada, la suite completa terminó **369/369** con ocho
exclusiones declaradas y ningún fallo. Los dos laboratorios sin prefijo
`verify_` pasaron por separado. La compilación Release iOS sin firma terminó
con código 0 y el ejecutable es Mach-O `arm64e`. El verificador del bundle
confirmó que XPF sigue enlazado y que `libgrabkernel2` no reapareció; los
fixtures de laboratorio no están dentro de `Eagle.app`. El build aún emite
33 advertencias de aislamiento de actor en Prepare. Esta evidencia no mide
el efecto de Dock o Island ni la restauración en iOS 26.

## Recibos aislados posteriores del 14 de diciembre

El [laboratorio del log nativo](eagle-diagnostic-native-owner-gate-2026-12-14.md)
extrae los helpers productivos de DarkSword y utils. Reprodujo una línea
duplicada por la entrega nativa y Swift, y un historial dividido si el nombre
`eagle.log` cambia antes de la primera apertura nativa. El callback Swift final
está modelado con un descriptor, no ejecutado en Eagle. La revisión aprobó el
fixture como puerta para diseñar un único propietario de E/S; no se retiraron
los escritores actuales.

El [diario con huella de contenido](eagle-kcache-journal-content-digest-2026-12-14.md)
rechaza en el modelo cambios persistentes dentro del mismo inode de activo o
backup y conserva el backup modificado. Pasaron los diez cortes y la revisión
independiente. El caso A→C→A demuestra que dos hashes correctos antes y
después no prueban qué bytes abrió XPF por pathname. El hash tampoco autentica
modelo/build. El diario permanece fuera de Prepare y del arranque.

El [recibo CPU de `EXC_GUARD`](eagle-guard-cpu-binding-receipt-2026-12-14.md)
rechaza un plan experimental si el hilo ya no apunta a la CPU registrada,
aunque esa CPU aún informe al hilo como activo. El fixture reprodujo el fallo
anterior y las tres pruebas con sanitizadores, 128 layouts y sintaxis arm64e
pasaron sobre la integración. Falta retener hilo/CPU durante toda la sesión,
propagar resultado por los llamadores reales y comprobar Restore físico. El
header no está conectado a `RemoteCall.m` ni a `thread.m`.

Estos tres cortes no cambian `EagleSources` productivo ni las matrices de iOS.
La suite **369/369** y el build combinado descritos arriba preceden a estos
fixtures; no se repitieron porque las verificaciones enfocadas pasaron y los
dos primeros cambios solo añaden scripts/documentación. La rama aislada del
recibo compiló Release arm64e sin firma y confirmó que el header candidato no
se empaqueta. No se generó IPA.

## Segunda revisión de implementación del 14 de diciembre

El [ciclo completo del logger](eagle-diagnostic-full-cycle-gate-2026-12-14.md)
ejecuta el logger Swift productivo junto con los helpers nativos extraídos.
Reproduce el duplicado del callback actual. Un callback solo visual evita ese
duplicado en rotación, captura, borrado y reapertura, pero deja el historial
dividido si el primer open nativo ocurre después de sustituir `eagle.log`.
La revisión independiente aprobó el laboratorio y descartó promover esa
solución parcial. Un sink único sigue pendiente.

El [laboratorio de limpieza `EXC_GUARD`](eagle-guard-cleanup-observation-gate-2026-12-14.md)
ejecuta los cuerpos productivos extraídos sobre ocho hilos simulados. Cuatro
fallos inyectados dejan limpieza sin observar; su puerta estricta falla de
forma intencional. La rama PACIA con `paciaResult=nil` expone una omisión si
se habilitara, pero su bandera actual permanece en `NO`; no se declaró un
fallo activo de esa rama. No se cambiaron `RemoteCall.m` ni `thread.m`.

La [prueba de entrada XPF](eagle-xpf-shipped-input-contract-2026-12-14.md)
enlaza un probe arm64e al dylib incluido y ejecuta una reconstrucción
histórica en macOS. Esta última abrió B durante A→B→A y abrió una instantánea
privada de A tras el mismo cambio de nombre. La imagen sintética no produjo
offsets, y el dylib iOS incluido no se ejecutó. El uso de una instantánea
necesita aún paridad del binario real, identidad de kernel/build, diario y
prueba física antes de conectarse a Prepare.

El único cambio productivo de esta segunda revisión está en el
[creador ZIP](eagle-zip-exclusive-output-2026-12-14.md): abre su temporal con
creación exclusiva, escribe por el descriptor y comprueba su identidad antes
de publicar o borrar. Conserva el ZIP almacenado y sus límites ZIP32. Pasaron
cinco pruebas enfocadas en la rama aislada; sobre la integración pasaron las
pruebas de streaming, App Decrypt y frontera del archivo. La build Release
iOS sin firma de la integración terminó con código cero, Mach-O `arm64e`,
33 advertencias de aislamiento previas y ningún fixture en el bundle. La
suite **369/369** corresponde a la base anterior a este corte; no se repitió
tras las pruebas enfocadas y la revisión independiente. La carrera final
entre `lstat` y `rename` permanece si otro escritor controla el directorio.

No se generó IPA ni se ejecutaron Prepare, Apply, Restore o exportación de una
app en iPhone en esta revisión. Las ramas originales siguen conservadas.

## Tercera revisión de estabilidad del 14 de diciembre

Tres correcciones productivas, cada una con fallo reproducido antes del cambio
y revisión independiente, se integraron sin abrir nuevas versiones de iOS:

- [DarkSword publica el estado listo](eagle-process-ready-after-identity-2026-12-14.md)
  solo después de resolver `our_proc` y `our_task`, tanto al recuperar como al
  iniciar primitivas nuevas. El fixture con el cuerpo real observó la
  publicación temprana anterior; el nuevo orden pasó identidad, reinicio de
  cachés, logs y limpieza de Prepare. Los sockets y el estado KRW global
  todavía no tienen cierre comprobado.
- [Custom Media elimina de forma selectiva](eagle-custom-media-selective-delete-2026-12-14.md)
  el medio y su miniatura después de retirar la entrada de `Library.json`.
  La poda de borradores usa el mismo helper. Los fixtures reprodujeron el
  borrado recursivo de un directorio sustituto en ambas rutas y verificaron
  después que permanece intacto. Se conservan los límites de poda y pasaron
  las pruebas de Island, Dock, video, foto y Card.
- [La caché de estilos retira solo archivos](eagle-style-cache-file-only-2026-12-14.md)
  bajo los tres nombres de recurso. El caso anterior borraba recursivamente
  un directorio situado bajo `.entry`; `unlinkat` sobre el directorio abierto
  no desciende a ese ocupante. Pasaron los 24 casos, incluida la importación
  heredada de Lara y la retirada entre procesos. `clear()` conserva su
  borrado global del directorio administrado.

El [candidato de sink único](eagle-diagnostic-single-owner-product-candidate-2026-12-14.md)
pasó en laboratorio captura stdout/stderr, rotación, borrado, reapertura,
reemplazo de nombre, errores de escritura y estrés. El fixture comprueba las
cuatro líneas una vez en disco antes de `clear()`. Todavía no está conectado:
LogsView y ShareLink no comunican la identidad/falla del archivo, la cola
previa a una recuperación es volátil y faltan rutas de Prepare, utils y
`getbmhash`. Por eso no se sustituyeron los escritores productivos.

En la rama combinada, `verify_release_suite.py` terminó **369/369** con ocho
exclusiones declaradas. La compilación Release iOS sin firma terminó con
código cero; el ejecutable es Mach-O `arm64e`, XPF sigue enlazado,
`libgrabkernel2` no reapareció y los fixtures no están en `Eagle.app`.
Persisten 33 avisos de aislamiento de actor en Prepare. Ninguna de estas
pruebas demuestra Prepare, Apply, Restore o exportación física en iPhone; no
se generó IPA.

## Cuarta revisión de estabilidad del 14 de diciembre

- El borrado global de la [caché de Estilos](eagle-style-cache-durable-clear-marker-2026-12-14.md)
  ya retira solo sus archivos y los restos reconocidos de una migración
  interrumpida. Conserva archivos vecinos y no desciende en directorios
  sustitutos. Si algún borrado falla, la interfaz avisa y permite reintentar.
  Un marcador sincronizado en Application Support impide que la caché Lara
  reaparezca tras reiniciar aunque se pierda la preferencia de borrado. Los
  31 casos incluyen fallos de permisos, enlaces y dos procesos; un simulador
  iOS 26.5 comprobó la ruta y los `fsync` necesarios, no un iPhone físico.
- [Island conserva el caché anterior](eagle-island-cache-swap-2026-12-14.md)
  hasta publicar fotogramas y manifiesto. Si falla cualquiera de esos pasos,
  intenta devolver el directorio anterior; si también falla la reversión,
  conserva el respaldo privado y declara error. Pasaron 70 escenarios del
  paquete en simulador y los verificadores de catálogo y flujo. No hay aún
  recuperación automática de ese respaldo tras reiniciar.
- El [buffer de Prepare](eagle-prepare-diagnostic-attempt-boundary-2026-12-14.md)
  invalida temporizadores del intento anterior y vacía los mensajes nativos
  pendientes antes de publicar el resultado. Un progreso tardío ya no puede
  reemplazar el valor terminal. Los [dos contadores de DarkSword](eagle-darksword-progress-retry-2026-12-14.md)
  reinician el progreso general y el tramo de escaneo al repetir Prepare;
  sus fallos anteriores se reprodujeron con los cuerpos C reales. No cambian
  el resultado, los sockets ni la admisión del motor. Un callback C que llega
  después de instalar un intento nuevo aún carece de ID para atribuirlo.

La [retirada individual de recursos heredados](eagle-style-cache-item-retirement-2026-12-14.md)
también guarda una marca por URL fuera de Caches antes de borrar sus archivos.
Al llegar a 1024 marcas falla solo esa retirada, conserva la entrada actual y
permite que otras URLs Lara sigan migrando; no instala una marca global. Los
dos fallbacks actuales de Passcode y Wallpaper registran el fallo y siguen
con una descarga nueva para preservar su recuperación. Pasaron 36 casos de
caché, las etapas multiproceso, los fallbacks extraídos y las pruebas
dirigidas de recuperación y transporte. Si la retirada falla y más tarde se
purga Caches, esa URL puede necesitar otro refresh; no se declara una
garantía duradera para ese intento fallido.

El laboratorio aislado `dfa49c4d` probó recuperar un backup Island sin
moverlo ni borrarlo, pero **no se integró**: después de validar sus PNG,
`eagle_install_island_live_texture` vuelve a abrirlos por pathname sin
comprobar hash o inode. La sustitución entre ambas lecturas quedó reproducida;
el lector nativo debe fijar o verificar cada fotograma en su punto de uso
antes de habilitar la recuperación automática.

El [gate de persistencia del logger](eagle-diagnostic-persistence-boundary-2026-12-14.md)
probó segunda instancia, apertura fallida y pérdida de cola volátil tras una
caída. Sigue siendo laboratorio: LogsView, ShareLink y las rutas nativas no
comparten todavía un único recibo de escritura. La
[auditoría de aislamiento](eagle-prepare-actor-isolation-audit-2026-12-14.md)
reprodujo un trap en un fixture con comprobaciones estrictas de actor. No
demuestra un cierre de Eagle Release; cambiar de hilo el logger sin preservar
el orden de escritura sería prematuro. Ambos cortes añaden solo scripts y
documentación.

En la integración, `verify_release_suite.py` terminó **370/371**, con ocho
exclusiones declaradas. El único fallo fue el pin histórico de `darksword.m`
en el verificador de logs, que aún esperaba el código anterior al reinicio de
progreso. Tras revisar y fijar las tres funciones cambiadas, el test aislado
y `--retry-failed` pasaron **1/1**. La compilación combinada Release iOS sin
firma terminó con código 0; `file` identificó Mach-O `arm64e` y el verificador
del bundle confirmó XPF enlazado y `libgrabkernel2` ausente. Persisten los 33
avisos conocidos de aislamiento de actor en Prepare. El laboratorio de
aislamiento pasó por separado. No se generó IPA ni se ejecutaron Prepare,
Apply o Restore en iPhone durante esta revisión. Las ramas originales se
conservan.

La suite completa anterior precede al retiro individual `40930191`. Tras
integrarlo pasaron `verify_style_resource_cache.py` (36 casos y etapas entre
procesos), `verify_style_cache_fallback_after_remove.py`, las pruebas de
recuperación y transporte de Estilos, Passcode y Wallpaper, y la pertenencia
de fuentes. El build combinado Release iOS sin firma volvió a terminar con
código 0 y Mach-O `arm64e`; XPF permaneció enlazado y `libgrabkernel2`
ausente. No se repitió la suite completa después de ese corte acotado.

## Quinta revisión de estabilidad del 14 de diciembre

La [reserva nativa de ASLR](eagle-aslr-native-lease-and-engine-seam-2026-12-14.md)
ahora impide que su lectura o cambio se cruce con Prepare en el build iOS
normal. Si Prepare ya posee la reserva, Tools recibe estado desconocido o
cambio no verificado. El fixture del adaptador pasó, al igual que las pruebas
de la reserva y el build aislado `arm64e`. El inventario actual conserva 378
referencias `ds_*` en 13 archivos fuera del adaptador: este corte no completa
la sustitución del KRW global.

El [límite de actor de Prepare](eagle-prepare-actor-isolation-audit-2026-12-14.md)
ya usa el logger Eagle desde el worker con escritura síncrona bajo sus locks;
la publicación de UI sigue en MainActor. Un fixture del código anterior
reprodujo `SIGTRAP` con comprobaciones de actor. El código nuevo pasó sin
avisos de actor, con una entrega visual y 150 carreras entre registro y
borrado sin divergencia observada. Si el borrado del archivo falla, Eagle
conserva los registros visibles y muestra error. Si el truncado se realiza
pero falla su sincronización, el archivo puede quedar vacío aunque la UI se
conserve; el resultado se trata como fallo. El build aislado Release `arm64e`
terminó sin los 33 avisos previos.

El [lector Island](eagle-island-readtime-identity-2026-12-14.md) recibe los
17 hashes de los fotogramas verificados y comprueba los mismos bytes que
decodifica mediante FD, `openat` y `O_NOFOLLOW`. Rechaza una sustitución por
otro PNG válido, enlaces y archivos demasiado grandes. El
[preflight PNG](eagle-island-png-preflight-2026-12-14.md) comprueba firma,
IHDR y 1200×500 antes de pedir a ImageIO la imagen. Las galerías Island y
Dock retienen sus paquetes temporales hasta que termina la llamada nativa;
una prueba optimizada mantuvo el fotograma disponible durante una pausa de
Apply y comprobó su limpieza al terminar. Pasaron las pruebas enfocadas,
70 escenarios del paquete Island y la animación en simulador iOS 26.5.
Este resultado no demuestra Apply ni Restore en un dispositivo.

La [lectura Swift de la caché Island](eagle-island-swift-frame-fd-read-2026-12-14.md)
también fija el directorio y cada archivo antes de medir, hashear y decodificar.
Rechaza FIFO, enlaces y sustituciones de ruta con un máximo de 2 MiB por
fotograma; los 70 casos del paquete y el build aislado `arm64e` pasaron.

El [lector Dock](eagle-dock-readtime-identity-2026-12-15.md) fija cada
fotograma remoto o importado mediante FD, cabecera y SHA-256 al momento de
Apply. El recibo por intento limita 16 MiB por frame y 64 MiB en total;
los estilos incluidos siguen en `imageNamed`. La prueba nativa rechazó PNG
sustituido, enlaces, FIFO y cabecera enorme; UIKit (81 casos), Store (23+9),
Apply remoto y estilos internos pasaron tras corregir un caso de 1×1 que la
revisión encontró. La [lectura del caché Dock](eagle-dock-cache-fd-read-2026-12-15.md)
también fija el directorio y cada archivo mediante FD, limita 16 MiB por
frame y 64 MiB por paquete, y rechaza enlaces, FIFO y sustituciones de ruta.
Pasaron su fixture de 1/17 frames, los 21 casos del contrato inyectado, la
compilación UIKit y la prueba de identidad nativa. La validación de un cache
hit sigue siendo síncrona en MainActor; falta medir su latencia máxima en un
dispositivo. La auditoría posterior detectó que, tras un cache miss, el hash
del ZIP, la extracción, validación y publicación de frames también se ejecutan
en MainActor después del `await` de descarga. La duración no se midió en un
iPhone; mover solo el cache hit dejaría esa segunda pausa posible. Se requiere
un worker que conserve cancelación, límites, recibos y commit reversible, con
medición antes de cambiar Store/UI.

La [recuperación selectiva de respaldo Island](eagle-island-backup-recovery-recheck-2026-12-14.md)
vuelve a usar una copia `.previous-...` sólo si el destino canónico falta y
17 archivos exactos coinciden con el manifiesto. No mueve ni borra esa copia;
el lector nativo comprueba nuevamente los hashes y ya abre FIFO sin bloqueo.
Pasaron 70 escenarios anteriores, nueve de recuperación/cancelación, la
sustitución por otro PNG válido y el flujo Apply/Restore en fixtures. Si el
destino canónico está ocupado, esta recuperación se omite y continúa el flujo
de descarga. La revisión posterior de publicación ya conserva ese ocupante en
vez de borrarlo, según el corte descrito más abajo.

La [limpieza de borradores de fondos](eagle-wallpaper-draft-fd-cleanup-2026-12-15.md)
ya captura la identidad del directorio creado y la comprueba durante la poda,
los fallos del builder y la limpieza posterior a la instalación. Un fixture
reprodujo en el código anterior el borrado de un directorio sustituto; la
limpieza por FD, cuarentena y lista de archivos propios rechazó las
sustituciones antes y después del movimiento. Los escenarios de 300 frames,
fuente activa, enlace y fallo parcial pasaron. La limpieza es conservadora y
puede dejar restos; el builder todavía escribe el contenido por rutas después
de crear la raíz. No se declara seguro frente a un escritor adversarial dentro
del mismo contenedor durante toda la construcción.

La suite de esta revisión pasó 381/383 controles en la primera pasada. Los dos
fallos eran fixtures desactualizados: el de kernelcache comparaba el logger
anterior y el de Prepare no modelaba la nueva reserva ASLR. Ambos se
corrigieron sin modificar admisión ni motor y pasaron 2/2 en la repetición.
Este recuento precede a la integración de la limpieza de borradores. Después
de integrarla pasaron su fixture de sustitución rojo/verde, el installer, el
ciclo de vida del borrador y 147 casos de rutas de fondos. El builder Swift
del mismo commit pasó imagen fija, profundidad, video y cancelación en
simulador; el ajuste posterior sólo restauró el pin textual Python y su parte
estática pasó sin repetir el simulador. El build Release iOS combinado sin
firma terminó con código 0, ejecutable `arm64e`, `libxpf` enlazado y sin
`libgrabkernel2` incluido o enlazado. No se generó IPA.

## Sexta revisión de estabilidad del 15 de diciembre

La [reserva nativa de VFS](eagle-vfs-native-lease-2026-12-15.md) inscribe los
siete métodos de datos del adaptador DarkSword antes del lock VFS. Una lectura
retenida impedía el inicio de Prepare en el fixture nuevo; en la base anterior
Prepare podía entrar durante esa lectura. Los retornos ocupados y el contador
de mutación siguen su contrato; pasaron los gates de Prepare, reserva nativa,
VFS y lectura de archivos. No se modificaron los offsets, la inicialización
ni las puertas por versión. En ese corte, un snapshot viejo del explorador
todavía podía iniciar su worker después de un Prepare completo y leer la
sesión nueva; las dos closures legacy fuera del adaptador y el laboratorio
`DISABLE_REMOTECALL` tampoco quedan cubiertos por este corte.

La [publicación Island con destino ocupado](eagle-island-occupied-cache-preservation-2026-12-15.md)
ya conserva bajo `.preserved-*` el archivo, directorio o enlace inválido que
ocupaba el nombre canónico. En la base, una publicación correcta podía borrarlo
al eliminar la copia `.previous-*`. El commit serializa publicaciones del
proceso, revalida una caché válida aparecida durante la descarga, limita a
ocho copias por tema y rechaza identidades cambiadas antes de restaurar.
Pasaron 11 casos nuevos de ocupación/concurrencia, nueve de recuperación y
70 escenarios del paquete con UIKit/ZIP en simulador, más identidad nativa,
respaldo y 640 acciones enfocadas. Los retenidos siguen en Caches y iOS puede
purgarlos; `FileManager` deja una carrera entre procesos. El cupo es por
objetos, no por bytes, y su error conserva el mensaje genérico de la galería.
Si falla el manifiesto tras publicar frames y cambia la identidad del
respaldo, la caché nueva puede quedar presente, pero el executor recibe error
y no inicia Apply físico.

Después de integrar ambas revisiones pasaron los fixtures enfocados de
recuperación e identidad Island, el flujo Island de 640 casos y la reserva VFS.
El build Release iOS combinado sin firma terminó con código 0: ejecutable
`arm64e`, `libxpf.dylib` en el bundle y ninguna copia de `libgrabkernel2`.
Estas comprobaciones no prueban Apply/Restore en un teléfono. No se generó IPA.

## Séptima revisión de estabilidad del 15 de diciembre

El [snapshot del explorador VFS](eagle-vfs-browser-session-generation-2026-12-15.md)
ahora captura la generación nativa de Prepare y reserva esa generación para
cada listado, lectura, consulta de tamaño y chunk. El fixture rojo reprodujo
que un trabajo en cola de la sesión anterior leyera la nueva; el verde rechaza
esa lectura. Pasaron los fixtures de reserva nativa, listado y contenido en la
rama aislada y tras integrarla, más una compilación Release `arm64e` sin firma.
El navegador no mezcla bytes nativos de sesiones distintas por esa ruta.
El [guardado de FileView](../../EagleSources/views/fm/FileView.swift) ahora
rechaza la publicación tardía de una vista previa VFS/híbrida y libera su
temporal. Save reserva la sesión capturada hasta terminar la escritura; si ya
cambió, falla y recarga. Los fixtures de Save y de preview pasaron después de
integrarlos, junto a 80 casos del editor. [Replace VFS](eagle-directory-replace-session-2026-12-15.md)
también conserva la generación de las filas publicadas, rechaza un callback
tardío y reserva esa sesión durante la escritura. Su fixture de carrera falló
en la base y pasó tras integrar; dos builds Release `arm64e` aislados pasaron.
El [token de publicación del menú](eagle-directory-replace-publication-2026-12-15.md)
cierra además el caso donde una fila vieja vuelve a aparecer con la misma
ruta tras recargar: el menú conserva el snapshot de su propia fila y falla si
el token ya no coincide. Store y bindings pasaron tras integrar. La
[fuente del portapapeles VFS](eagle-vfs-clipboard-source-generation-2026-12-15.md)
conserva ahora la generación de la fila copiada. Replace VFS reserva tanto
destino como fuente; Paste y Replace SBX también reservan una fuente VFS
durante la copia. Si Prepare cambió, fallan antes de tocar el destino.
Pasaron los fixtures de sesión y acciones del portapapeles, Store, rutas y
bindings tras integrar. La identidad de la ruta y sus bytes dentro de una
misma generación siguen sin fijarse. El guard de Chmod/Chown se añadió en
el corte posterior.

La [expansión Dock](eagle-dock-package-expansion-limit-2026-12-15.md) ahora
rechaza un frame declarado mayor de 16 MiB o más de 64 MiB expandidos en el
paquete antes de descomprimir. El [límite de entradas ZIP](eagle-dock-package-entry-limit-2026-12-15.md)
rechaza más de 4096 registros antes de analizarlos. Se conservaron el orden y
la regla de nombres, incluidos duplicados dentro del presupuesto. Pasaron
1.060 casos de inventario, 18 ZIP reales y el fixture 4096/4097 tras integrar;
la rama aislada también pasó Store en simulador iOS 26.5 y Release `arm64e`.
Una revisión independiente abrió 498 ZIP locales distintos presentes en 595
rutas, todos dentro de los nuevos límites. La preparación completa sigue
siendo síncrona en MainActor y no se ha medido latencia física ni todo el
catálogo remoto futuro.

Las dos callbacks VFS sin uso en la carga normal de FileView que aún llamaban
`vfs_filesize`/`vfs_read` directamente ahora pasan por el
[motor seleccionado](eagle-file-content-live-vfs-routing-2026-12-15.md).
El manager rechaza tamaño/chunk sin VFS listo, count fuera de 1 MiB, offset
inválido y respuestas vacías o excesivas. Su fixture rojo/verde y bindings
pasaron tras integrar; la rama aislada compiló Release `arm64e` sin firma.

El [adaptador de permisos APFS](eagle-apfs-permission-native-lease-2026-12-15.md)
ahora reserva la sesión nativa antes de `apfs_mod`/`apfs_own` y exige
`ds_is_ready()`. Así falla limpio durante Prepare o antes de tener KRW listo;
la reserva permanece hasta terminar la lectura posterior de comprobación.
Pasaron 9 casos de modo, 15 de propietario, cinco del pipeline de iconos y el
fixture de lease APFS tras integrar. La [hoja de Chmod/Chown](eagle-apfs-permission-sheet-generation-2026-12-15.md)
ahora captura la fila, su publicación y su generación al abrir el menú; falla
antes de `clearImmutable` o de APFS si Prepare cambió la sesión, incluso si
la misma ruta reaparece. En SBX sin VFS listo mantiene esta capacidad cuando
el motor nativo está preparado. Los fixtures de Store y permisos pasaron tras
integrar y la rama aislada compiló Release `arm64e`. El lease no fija el
destino de un symlink ni serializa escrituras APFS al mismo nodo por sí solo.

La [identidad del destino APFS](eagle-apfs-pinned-path-identity-2026-12-15.md)
mantiene abierto un descriptor no bloqueante de archivo o carpeta durante la
mutación y su comprobación. Conserva el seguimiento de un symlink estable,
pero rechaza FIFO, punteros nulos y una ruta que cambia de inode antes de
devolver éxito. El fixture con `apfs.m` real reprodujo en la base el bloqueo
por FIFO y falsos éxitos tras sustituir ruta/enlace; pasó tras integrar. La
rama aislada compiló Release `arm64e`. Un cambio de ruta anterior al `open`
todavía puede alterar la selección; si cambia después de empezar, puede
haberse mutado el objeto original y devolver fallo sin rollback. No se ha
verificado el efecto en dispositivo físico.

El [modo Chmod](eagle-apfs-chmod-preserve-type-2026-12-15.md) introducido como
`755` antes se escribía sin los bits de tipo y podía devolver fallo tras la
mutación. El código nativo ahora toma el tipo del descriptor fijado para una
solicitud de solo permisos, conserva el contrato de modo completo usado por
OTA/Screen Time y rechaza un tipo explícito incompatible antes de escribir.
El fixture mostró el fallo previo en archivo y carpeta y pasó tras integrar;
el commit aislado compiló Release `arm64e`. No se infiere de ello un Chmod
físico correcto en todas las versiones.

En [OTA y Screen Time](eagle-system-plist-metadata-failures-2026-12-15.md),
un fallo de `apfs_own` o `apfs_mod` después de escribir el plist ya no devuelve
éxito completo; la salida advierte que puede haber cambios parciales. La
[lectura de `disabled.plist`](eagle-launchd-plist-read-failclosed-2026-12-15.md)
ahora aborta antes de `O_TRUNC` si falla la ruta remota, el transporte,
`mmap`, la lectura, el cierre, el tamaño o el parseo. El fixture rojo reprodujo
que un error se convirtiera en diccionario vacío y el verde preserva claves
ajenas. Pasaron los fixtures de lectura, metadata, lease y UI de ambas
funciones tras integrar. Un plist ausente o de 65.536 bytes o más falla
explícitamente; todavía existe una carrera entre la lectura y la apertura
posterior para escribir. Las
[preferencias de Screen Time](eagle-screentime-prefs-staging-2026-12-15.md)
ahora exigen un backup regular y válido antes de borrar, usan `unlink` para
evitar eliminación recursiva y restauran desde un archivo preparado y validado
antes del `rename`. Enable sigue intentando reactivar los servicios aunque
falle esa restauración, pero devuelve fallo parcial. El fixture rojo mostró
que un backup fallido antes borraba las preferencias y devolvía éxito; el
verde, el lease nativo y las comprobaciones OTA/ST pasaron tras integrar.
Prefs y launchd no son una transacción conjunta; un backup antiguo se conserva
como punto de restauración, incluso si las preferencias cambiaron después.

El [bypass de tres apps](eagle-three-app-verified-result-2026-12-15.md)
conserva el intento de quitar el xattr aunque falle `setOwner`, pero solo
cuenta una app si `getxattr` confirma `ENOATTR`. El fixture incluyó ese fallo
de propietario, el caso de xattr persistente y el xattr previamente ausente;
pasó tras integrar. Las [descargas de fuentes](eagle-font-repository-stale-download-2026-12-15.md)
ya no publican un archivo que termina después de eliminar su repositorio.
El temporal se limpia y no se borra la caché anterior. El fixture reprodujo
el fallo previo y pasó con descarga normal, eliminación durante una descarga
y eliminación seguida de volver a añadir la misma URL; los tests de Store,
transporte, catálogo y límites pasaron en la integración.
La [publicación de caché](eagle-font-cache-atomic-publish-2026-12-15.md)
prepara y valida una copia junto al destino y usa `rename` para publicarla:
un fallo de copia, validación o sustitución conserva el archivo anterior.
El [confinamiento de nombres](eagle-font-cache-atomic-publish-2026-12-15.md)
rechaza un nombre con `%2F`/`%5C` decodificado, componentes `.` o `..` y
rutas que no queden directamente dentro del repositorio previsto. El fixture
rojo mostró un escape de ruta y una caché anterior perdida; los verdes para
fuente y emoji, catálogo, guía, transporte y límites pasaron tras integrar.
Persisten sustituciones de ruta entre comprobación y uso, un posible temporal
tras un cierre abrupto y latencia física sin medir al copiar y validar hasta
64 MiB en MainActor.

## Cierre de la suite de integración del 15 de diciembre

En la base `67cf41f6`, `verify_release_suite.py` registró **382/397** controles
aprobados, 15 fallidos y ocho exclusiones explícitas en
`build/release-95-checks/results.json`. Ocho fallos tenían correcciones
concretas, integradas entre `9ff2cef6` y `efe90c02`. La reserva de lectura del
explorador VFS pasó al módulo Core para que ese módulo compile por separado.
Los otros siete controles se corrigieron en sus verificadores: los fixtures de
OTA/Screen Time comprueban la limpieza también tras una lectura remota
incierta; el inventario nativo registra las llamadas de comprobación de
preparación APFS ya revisadas; la navegación de prueba de Dock recorre sus 428
estilos con trabajo acotado; los dos hosts de lectura de archivos modelan los
callbacks nuevos del motor seleccionado; y los pins de barra de estado y
fuentes incluyen solo los dos cambios posteriores revisados del manager para
lecturas VFS. Estos ajustes de fixtures no abren una ruta de Apply ni cambian
las matrices de compatibilidad.

Los siete fallos restantes llegaron a `simctl bootstatus` al iniciar
simuladores iOS 26.5 y agotaron su espera antes de ejecutar la comprobación de
animación Dock, frame UIKit Dock, Store Dock, servicios de galería, paquete
Island, constructor de fondos o compartir fondos. La causa del bloqueo al
arrancar el simulador no está determinada; esos siete controles siguen
**sin resultado funcional** en esta pasada. Los logs de CoreSimulator por sí
solos no prueban la causa. La suite completa todavía no se ha repetido sobre
la combinación final. Las comprobaciones locales, los builds y los tests de
simulador anteriores no sustituyen Prepare, Apply ni Restore en un iPhone real;
esta revisión no declara compatibilidad de efectos en iOS 26 ni independencia
nativa total.

En la combinación final `efe90c02`, las ocho comprobaciones corregidas pasaron
por separado: módulo Core Debug y Release (137 fuentes Core y 74 adapters
aislables), limpieza remota auxiliar, filtros Dock, inventario nativo, barra de
estado, destinos de fuentes y los dos lectores de archivos. También pasaron
las comprobaciones de bindings de lectura, portapapeles y directorios. El
build completo Release para iPhoneOS terminó correctamente con ejecutable
`arm64e` y `libxpf.dylib`; no se generó IPA. Al repetir una de las siete
comprobaciones de simulador (`verify_eagle_dock_frame_uikit.py`), las
validaciones UIKit previas pasaron, pero el nuevo simulador temporal iOS 26.5
permaneció en BackBoard durante tres esperas de 55 s y se eliminó al salir.
Su estado «Booted» previo a la limpieza quedó en
`/private/tmp/eagle-dock-frame-sim-state.txt`, con el log de repetición en
`/private/tmp/eagle-dock-frame-sim-retry.log`. Las otras seis no se repitieron
en esta combinación porque el bloqueo de arranque sigue sin resolverse.

## Ronda posterior del 15 de diciembre: archivos y Restore Dock

`c6a2ad14` limita a 4.096 las entradas de cada `.tendies` antes de que el
lector ZIP construya todos sus registros o cree la carpeta temporal. La
[prueba de frontera](eagle-tendies-entry-limit-2026-12-15.md) acepta y extrae
4.096 entradas sin descriptor y rechaza 4.097 antes de extraer; los tests de
instalador y archivo compartido también pasan. La muestra local de 2.022 ZIP
legibles alcanzó como máximo 93 entradas, sin probar todos los paquetes
futuros. El motor y la admisión de dispositivos no cambiaron.

`87119e45` convierte únicamente el rechazo por más de 4.096 entradas en un
mensaje específico en inglés, español, chino, ruso y vietnamita. La prueba del
instalador confirma que ese archivo falla antes de acceder al motor y que un
ZIP malformado diferente conserva su error anterior. Pasaron los verificadores
de localización y el build aislado del archivo Core.

`8e390e34` conserva un
[laboratorio de Restore Dock](eagle-dock-restore-readback-2026-12-15.md) que
reproduce un éxito falso cuando la eliminación de un overlay falla o no tiene
efecto. No cambia `rc.m`: la lectura recursiva obvia con `viewWithTag:` está
vetada por un cuelgue físico previo en Dock, y la lectura de `subviews` también
puede atrapar en iOS 18.6. Por tanto, el laboratorio describe un riesgo
pendiente, no una restauración ya corregida.

`4a05c902` permite que el verificador de servicios de galería continúe tras
30 s de espera de `simctl bootstatus` únicamente si expira el plazo: el
binario CLI real debe ejecutarse y aprobar sus aserciones por `simctl spawn`.
Pasó en tres simuladores iOS 26.5 temporales distintos; un segundo arranque
del mismo temporal no resolvió la espera de BackBoard. Los demás verificadores
con UIKit, AVFoundation o `UIApplication` conservan su barrera anterior:
Dock Store fue intermitente, Dock Frame bloqueó su binario y las otras pruebas
no tienen suficientes repeticiones para cambiar el criterio. Esto valida
solo la lógica de servicios de galería ejecutada por consola, no renderizado,
SpringBoard ni efectos físicos.

Después de integrar estos cortes, los verificadores de frontera Tendies,
instalador, archivo Core, localización general y vietnamita pasaron en la rama
conjunta. `verify_eagle_gallery_services.py` volvió a pasar en otro simulador
iOS 26.5 temporal: `bootstatus` quedó pendiente, pero el binario real aprobó
sus pruebas de identidades, concurrencia e idioma y el temporal se eliminó.
El build completo Release iPhoneOS sin firma terminó con código cero;
`Eagle.app/Eagle` es Mach-O `arm64e`, incluye `libxpf.dylib` y no incluye
`libgrabkernel2.dylib`. No se generó IPA ni se ejecutó Eagle en un iPhone en
esta ronda. La suite completa no se repitió tras estos cambios; sus seis
verificadores de simulador aún pendientes no se presentan como aprobados.

## Ronda de integridad y coordinación del 15 de diciembre

`89208f52` hace que Restore Dock devuelva fallo cuando el lookup, la lectura
de su retorno o el envío de `removeFromSuperview` fallan explícitamente. El
[fixture de transporte](eagle-dock-restore-readback-2026-12-15.md) conserva
el Restore idempotente. Una llamada aceptada sin efecto todavía puede dar un
éxito aparente: no se añadió una lectura recursiva del Dock porque esa ruta
ya produjo un cuelgue físico. El resultado visual y el estado de la capa base
siguen pendientes de prueba en dispositivo.

`509a0a46` limita los paquetes Passcode de Styles a 4.096 entradas ZIP,
128 MiB de expansión declarada y 8 MiB por imagen candidata. También rechaza
antes de la primera escritura imágenes de más de 8 MiB entregadas por la
composición. El [fixture de fronteras](eagle-passcode-style-zip-bounds-2026-12-15.md)
comprueba diez dígitos válidos, ambos lados del límite de entradas y rechazos
antes de extraer. Los 88 paquetes `.passthm` locales inspeccionados quedan
dentro de esos límites; la muestra no representa futuros paquetes.

`d5ef05e5` y `8eed47f7` añaden un
[recibo previo de Wallet](eagle-wallet-card-backup-receipt-2026-12-15.md) para
las copias originales nuevas de Card. Tamaño y SHA256 comprueban la copia
aun si queda una marca pendiente tras una interrupción. La marca permanece:
si desaparece el recibo, la copia nueva no vuelve a la lectura heredada.
Las copias anteriores sin marca ni recibo conservan su comportamiento. La
pérdida simultánea de ambos registros sigue sin distinguirse de una copia
heredada; no se afirma durabilidad ante pérdida de energía ni prueba física
del VFS de Wallet.

`0d379e79` reserva un token para cada operación que modifica Passcode desde
su vista o desde Styles. La [prueba de intercalado](eagle-passcode-crossflow-2026-12-15.md)
rechaza intentos cruzados y verifica que una finalización antigua no libere
el token actual; Styles sin Passcode sigue disponible. La compuerta no cubre
otras aplicaciones ni impide que una vista previa lea durante una escritura.

Los fixtures de estas cuatro correcciones, las pruebas de idioma, el flujo
Swift de Restore Dock y la compilación aislada Debug/Release del módulo Core
pasaron en la integración. El build completo Release iPhoneOS sin firma
registró `BUILD SUCCEEDED`, y una repetición incremental terminó con código
cero. `file` identificó `Eagle.app/Eagle` como Mach-O `arm64e`;
`verify_no_grabkernel_dependency.py --app` confirmó `libxpf.dylib` y la
ausencia de `libgrabkernel2.dylib`. Tras integrar la compuerta, el fixture
de intercalado, la prueba de imagen Passcode excesiva y el verificador de
vietnamita/chino/ruso volvieron a pasar. No se generó IPA.

El simulador iOS 26.5 temporal siguió detenido en la espera de BackBoard en
dos modelos y una sonda CLI agotó su plazo de arranque en esta ronda. Los seis
verificadores de simulador todavía pendientes no se cuentan como aprobados.
No hay nueva prueba física de Prepare, Apply, Restore ni efectos en iOS 26.

## Revisión posterior: índice multimedia, Card y permisos

`79c2d1fd` usa una [lectura acotada por descriptor](eagle-custom-media-index-bounded-read-2026-12-15.md)
para `Library.json` de medios propios. Así, una sustitución después de la
comprobación inicial de tamaño no permite una segunda lectura sin límite ni
seguir un enlace simbólico. Se conservan el formato y la cuota de 256 KiB;
pasaron los fixtures del Store y de dos guardados concurrentes.

`55411716` y `14c1eaec` endurecen el
[padre del recibo de Card](eagle-wallet-card-backup-receipt-2026-12-15.md).
Un enlace simbólico en ese padre no autoriza la publicación de un recibo
nuevo. Las copias heredadas sin marcador siguen legibles; una copia nueva
marcada se bloquea si no hay recibo fiable. El fixture reprodujo el desvío
anterior y pasó tras el cambio. Sigue existiendo una ventana de sustitución
concurrente de la ruta; no se afirma confinamiento completo.

`1243305a` liga los [permisos de archivos](eagle-selected-file-permissions-2026-12-15.md)
a la capacidad del motor elegido por Prepare. DarkSword preparado entrega el
mismo adaptador anterior; un motor sin esa capacidad o un Prepare no
verificado no hereda permisos de la sesión global de DarkSword. Pasaron los
fixtures de permisos, iconos y bindings en la rama conjunta. Este corte no
reemplaza el KRW nativo ni demuestra independencia total.

`fa8ecd25` impide [recrear una copia original perdida de Passcode](eagle-passcode-lost-original-guard-2026-12-15.md)
desde el tema aplicado por la vista directa. La ruta del dígito queda marcada
antes de escribir, y un nuevo Apply o Restore incompleto se detiene si la
copia desapareció. La prueba reprodujo el fallo anterior y verificó el
rechazo tras crear otra instancia del gestor; las copias Lara heredadas
siguen legibles. La marca de `UserDefaults` no es una transacción durable y
las aplicaciones anteriores no la tienen. Styles almacena sus originales
por separado: Styles seguido de Apply directo aún necesita un puente seguro.

La combinación hasta `fa8ecd25` compiló Release iPhoneOS sin firma con
`xcodebuild` exit 0; `file` confirmó Mach-O `arm64e` y el verificador de
dependencias confirmó `libxpf.dylib` sin `libgrabkernel2.dylib`. El módulo
Core compiló por separado en Debug y Release. No se generó IPA ni hubo prueba
física nueva.

El puente Styles→Passcode directo sigue aislado por una limitación de
procedencia histórica. `313cb351` introdujo `CompletePasscodeOriginalStore`
después de los commits `51a5cf65` y `facdacc1d`, que ya permitían aplicar
Styles. La ausencia de una ruta en el plist antiguo, por tanto, no demuestra
que el dígito visible sea de fábrica. Una migración segura necesita un recibo
de procedencia por ruta para operaciones nuevas y una decisión conservadora
para historial ambiguo; no se integró una inferencia basada solo en ausencia.

## Ronda de composiciones y recuperación del 15 de diciembre

`6c5cac35` limita a 64 MiB la lectura y escritura del
[índice de composiciones](eagle-composition-store-bounds-2026-12-15.md).
Las lecturas usan el descriptor abierto con `O_NOFOLLOW` para el archivo final;
pasaron 21 casos y cuatro etapas entre procesos. Un plist histórico mayor se
conserva, pero bloquea las operaciones hasta una recuperación manual. La
comprobación no elimina carreras en los directorios padres.

`38daa1d5` y `038964f0` añaden
[recibos de originales nuevos de Passcode](eagle-passcode-original-receipts-2026-12-15.md)
con ruta, tamaño y SHA256. Un original nuevo alterado o un recibo requerido
ausente detiene Apply y Restore; una copia perdida solo se rehace si el dígito
actual coincide con el hash registrado. Styles ya no usa el dígito visible
como supuesto original cuando existe evidencia directa inválida. Las copias
Lara y Eagle previas sin recibo conservan su lectura. Pasaron los fixtures
cruzados de Passcode y Styles. Los recibos y `UserDefaults` no forman una
transacción durable, y no se deduce procedencia de fábrica para historial
anterior a los recibos.

`aeaf4969` bloquea el
[borrado mediante rutas de descriptores desviadas](eagle-style-descriptor-path-safety-2026-12-15.md)
en Snapshot, Restore y Remove. Los fixtures pasaron con un enlace en
`descriptors`, un contenedor ajeno y múltiples raíces. La comprobación de
rutas sigue separada de las operaciones de `FileManager`: una sustitución
concurrente o un fallo de E/S tardío puede dejar una restauración parcial.

`241c8094` a `7db4d8d0` limitan la
[lectura y escritura de recuperación Styles](eagle-style-recovery-reader-bounds-2026-12-15.md)
a 1 GiB, preservan el mapeo de archivos grandes y ligan Begin, Commit y
limpieza al ID de transacción. Un Commit fallido conserva Pending y el Final
anterior; las siguientes partes se detienen. Tras relanzar, Undo rechaza un
Final antiguo cuando hay un Pending nuevo. Pasaron 31 casos de lectura, 48 de
almacenamiento y los fixtures de transacciones A/B/C en la rama conjunta.
Pending puede carecer de los destinos producidos por un efecto ya aplicado y
no equivale a Undo funcional; un registro histórico excepcional de más de
1 GiB queda intacto, pero exige recuperación manual.

`8b1ac2a8` añadió los seis mensajes de recuperación nuevos a vietnamita,
chino y ruso. El verificador específico pasó con 1.489 frases vietnamitas,
83 plantillas y cobertura literal en los tres idiomas; el verificador general
de localización también pasó en la rama conjunta.

Con todos estos cambios unidos, el build Release iPhoneOS sin firma terminó
con código 0. `file` identificó `Eagle.app/Eagle` como Mach-O `arm64e` y el
verificador de dependencias confirmó `libxpf` sin `libgrabkernel2`. También
pasaron los verificadores dirigidos de composiciones, Passcode, Styles,
descriptores y pertenencia de archivos al proyecto. No se repitieron los
verificadores de simulador, cuyo arranque de BackBoard quedó pendiente en
rondas anteriores; tampoco hubo Apply/Restore en dispositivo ni se generó IPA.

`573d4e5a` cierra una [reapertura de archivos de fondos por pathname](eagle-style-descriptor-bounded-fd-read-2026-12-15.md).
Snapshot ya comprobaba tamaño con metadatos; ahora abre cada componente con
`openat` sin seguir enlaces, compara inode/tamaño del archivo abierto y lo
lee con límite de 64 MiB por archivo y 192 MiB total. Restore comprueba cada
archivo escrito mediante una copia acotada al tamaño esperado. En integración
pasaron los fixtures de descriptores y de recuperación Styles. Sigue siendo
posible una mutación in-place del archivo mapeado, y Restore no es atómico.
Después de integrar `573d4e5a`, el build Release iPhoneOS sin firma volvió a
terminar con código 0; `file` confirmó Mach-O `arm64e` y el verificador de
dependencias confirmó `libxpf` sin `libgrabkernel2`. No se generó IPA ni se
probó el efecto en un iPhone.

## Versiones y criterio de apertura

En hardware admitido, iOS 26.0/26.0.1 puede intentar Prepare con el motor
actual; Dock/Island Apply siguen cerrados hasta verificar su renderer. La
[nota de iOS 26.1 de Apple](https://support.apple.com/en-us/125632) registra la
corrección de `CVE-2025-43520`, un fallo que permitía escritura de memoria de
kernel. Las versiones posteriores y el hardware MIE necesitan una ruta de
acceso con capacidad demostrada; no se obtienen quitando un `guard`. Los
adaptadores de contenedores pueden admitir solo sus funciones concretas.

Una candidata puede pasar a prueba física cuando cada operación que muta el
sistema tenga admisión específica, recibo, fallo limpio o estado incierto
visible, lectura posterior y Restore comprobable en fixtures. Entonces se
probarán por separado Prepare, Dock, Island, Card, video y Restore en un control
iOS 18 y en cada combinación nueva de modelo/build. Hasta entonces no hay una
base técnica para declarar compatibilidad universal ni independencia nativa
total.

## Actualización: IPA y prueba comunicada en iOS 18.6.2

Después de los builds sin firma anteriores se generó el IPA de prueba desde
`a06010bb`, con versión 1.0.7 (102), bundle
`com.leonardobaptiste.laracustom` y SHA-256
`973e3f12b86e1a0dd434ad31e555358f3ea4ca38ff97e7b42de006233a286afb`.
ZIP, firma ad hoc de app/`libxpf`, ejecutable `arm64e` y ausencia de
`libgrabkernel2` se verificaron localmente. La firma ad hoc necesita la firma
del método de instalación del tester y no incluye App Group para KAMUI.

El usuario [comunicó una prueba física](eagle-device-feedback-20261215.md)
en iPhone 16 Pro con iOS 18.6.2, incluido Restore. Informó fluidez y ausencia
de cierres durante esa sesión; activar y desactivar Aura Studio fue rápido.
La prueba no se extiende a iOS 26 ni sustituye la lectura posterior de cada
efecto en una matriz por modelo/build. La instalación y los logs del dispositivo
no se inspeccionaron en esta actualización.

El usuario también [comunicó Prepare exitoso en iOS 26](eagle-device-feedback-ios26-prepare-20261215.md).
El modelo no está confirmado (cree 15 Pro Max o 14 Pro Max); faltan la
versión/build exactas y la identidad del IPA para fijar la combinación probada.
El informe no valida efectos ni Restore en iOS 26.

**Aclaración del 20 de diciembre:** el usuario informó que en un iPhone 16 Pro
con iOS 26 también funcionaron Apply y otras funciones, y aportó un IPA 1.0.7
(102) distinto del de integración. La frase anterior describía el alcance del
primer reporte. El [registro actualizado](eagle-device-feedback-ios26-prepare-20261215.md)
conserva la nueva prueba comunicada y su huella; faltan la build exacta de iOS
y los resultados por función y Restore. El reporte no identifica todavía una
ruta de renderer para Dock/Island/Aura en la build 103.
