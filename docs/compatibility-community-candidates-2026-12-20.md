# Puertas de compatibilidad para pruebas de la comunidad — 20 de diciembre de 2026

Base: `integration/eagle-stability-2026-12-13`; candidato iOS 16:
`feature/eagle-ios16-native-renderer-20261220`. La ampliación posterior de Card
y Passcode está en `feature/eagle-access-expansion-20261220` y se describe en
[acceso alternativo por archivo](experiments/eagle-hotd0g-card-passcode-2026-12-20.md).
Esta matriz distingue **admisión
del motor**, **intento de una función**, **lectura nativa posterior**, **efecto
visible** y **Restore**. Los tres últimos no se deducen de una compilación.

La [matriz pública de Lara](https://github.com/rooootdev/lara/blob/main/README.md)
declara iOS 16.x como posible (con offsets aún no establecidos para todas las
combinaciones), 16.7.2 probado en un A12, 17.0–18.7.1 y 26.0–26.0.1 como
compatibles, y excluye 18.7.2+ y 26.1+. También excluye MIE en A19/M5. Eagle
admite intentos en ese mismo rango del motor en hardware de la era conocida;
la etiqueta «posible» de 16.x no se convierte en «probado».

| Versión y hardware elegible | Prepare | Funciones después de Prepare |
| --- | --- | --- |
| iPhone/iPad con iOS/iPadOS 16.x | Intento manual experimental con aviso y reporte | Las rutas de archivos comprueban su destino y copia antes de escribir. Hide Dock exige las dos recetas exactas. Esta rama añade un candidato nativo de Island para iPhone 14 Pro/Max y de Dock para iPhone; ambos exigen host real, lectura posterior y Restore. Battery Aura y Dock flotante de iPad quedan separados. No hay prueba física del efecto. |
| iOS/iPadOS 17.0–18.7.1 | Admitido | Conserva los renderizadores 17/18 y las rutas de archivos actuales, con sus comprobaciones propias. |
| iOS/iPadOS 26.0–26.0.1 | Admitido | Island y Dock Gallery, Custom Media, Aura Studio y Scenes pueden intentar rutas nativas 26 separadas. Hide Dock puede intentar su ruta de archivos. Cada una falla si falta el host o el material esperado. Battery Aura conserva su límite técnico 17/18. |
| iOS 18.7.2+, 26.0.2+ o hardware MIE/futuro no reconocido | No se inicia DarkSword completo | Los proveedores parciales de archivos/fondos se evalúan por separado; no se presenta Prepare como disponible. |

Prepare no ejecuta una comprobación física previa de todos los offsets y SoC.
Por eso las combinaciones 16.x son una **posibilidad de prueba**, no una
garantía de que el exploit termine; un fallo puede reiniciar el dispositivo.
La pantalla Access avisa junto al botón y el informe manual incluye modelo,
build de iOS, build y UUID del ejecutable de Eagle, estado de Prepare,
diagnóstico de admisión y fragmentos limitados de logs. Los intentos de
Gallery registran acción, versión/build, resultado nativo y estado de
verificación sin incluir rutas de recursos importados.

En iOS 26, un resultado positivo de SpringBoard verifica solamente las
etiquetas/host que Eagle pudo releer en esa sesión. El usuario debe comprobar
por separado si el efecto se ve, si persiste durante el uso y si Restore
recupera la apariencia. Un host ausente termina antes de escribir; un
rollback incierto retira la insignia local y pone en cuarentena la sesión.
Los detalles y códigos están en el
[candidato nativo de iOS 26](experiments/eagle-ios26-renderer-candidate-2026-12-20.md).

El [candidato de iOS 16](experiments/eagle-ios16-native-renderer-candidate-2026-12-20.md)
abre Island y Dock por superficie y hardware elegible. Su resultado positivo
también significa lectura nativa, no apariencia visible comprobada. Las rutas
de iOS 17/18 y 26 permanecen separadas.

Passcode y Styles conservan la prioridad de cachés TelephonyUI 8–15. Si no
existen, pueden descubrir una generación numérica posterior únicamente
cuando hay un candidato único con variantes completas 0–9, archivos PNG
regulares, tamaños acotados y lectura sin seguir enlaces. Si el diseño cambió,
o hay dos candidatos completos, no escriben. Esto permite recibir reportes
de formatos nuevos sin adivinar la carpeta activa ni perder Undo/Restore.
La ruta nueva exige acceso local verificable; un destino visible solo por VFS
no se elige porque el contrato actual no ofrece una comprobación equivalente
de enlaces e identidad.

## Alcance de otros motores

DarkSword sigue siendo la ruta principal de Prepare y de los efectos actuales.
El adaptador hotd0g integrado es **aditivo y por función**: Card y Passcode
pueden sondear sus archivos concretos cuando su ruta DarkSword no está
disponible. El resultado depende de acceso, lectura, copia, escritura y Restore
en el dispositivo; el adaptador no amplía Prepare ni los efectos de SpringBoard.
Otros destinos de archivo o PosterBoard requieren su propio proveedor cuando
se demuestre acceso, lectura posterior y Restore en la versión concreta.
La selección ocurre antes de esa operación; nunca se cambia de proveedor
dentro de una sesión DarkSword parcialmente ejecutada.

[worse_query](https://github.com/forcequitOS/worse_query/blob/main/README.md)
y [hotd0g](https://github.com/lostfnm/hotd0g) son rutas de acceso a archivos
con alcance y requisitos propios; no entregan la llamada remota a SpringBoard
ni las primitivas completas de DarkSword. Eagle conserva un experimento de
PosterBoard para versiones posteriores, pero **su importación y Restore están
pausados**: un laboratorio reprodujo una carrera capaz de borrar otro
descriptor. Se mantienen diagnóstico y recibos. Esas rutas no se anuncian
como Prepare ni como compatibilidad de todos los efectos. No se copió un motor
externo a la ruta estable de DarkSword; hotd0g se incorporó como adaptador
aislado de Card y Passcode. La
[contención específica](experiments/eagle-posterboard-mutation-pause-2026-12-20.md)
registra las entradas bloqueadas y el trabajo de recuperación pendiente. La
[comparación técnica](architecture/eagle-engine-alternatives-2026-12-15.md)
registra procedencia, licencias y capacidades pendientes. La
[búsqueda ampliada](architecture/eagle-github-provider-survey-2026-12-20.md)
incluye AirLift/AirCard, Geod-MCM, BookRestore, KFD, MDC y proyectos de
PosterBoard. Sus rangos publicados tampoco habilitan Prepare ni Apply global:
la capacidad se decide por función, destino, build y firma efectiva.

| Proveedor parcial | Rango y destino declarados por el autor | Estado en Eagle |
| --- | --- | --- |
| hotd0g | Declara iOS 15.0–27.3 RC y lectura/escritura de rutas móviles bajo `Library`, `Media` y `Containers`; código GPL-3.0. | Integrado como candidato aislado para Card y Passcode: rutas exactas, lectura, copia, escritura y Restore verificados por código y pruebas locales. Acceso y efecto físico pendientes por dispositivo; no ofrece RemoteCall. |
| worse_query | Declara iOS 26.0–26.7.2 y 27.2, exige App Group y enumera contenedores concretos. | La comparación PosterBoard permanece diagnóstica. Resolver primero la carrera de Restore selectivo y luego comprobar firma App Group real; no exponerlo como acceso global a archivos ni como motor Dock/Island. |

Los rangos de la segunda columna son declaraciones de sus autores, no resultados
de Eagle en dispositivos. El código hotd0g integrado pasó revisión de
procedencia y conserva [licencia y aviso](../EagleSources/licenses/NOTICE_hotd0g.md);
la concesión del archivo exacto, el efecto visible y la restauración física
siguen sin comprobarse en un iPhone con esta rama.

La [API pública original de hotd0g](https://github.com/lostfnm/hotd0g/blob/main/poc/hotd0g/Hotd0gShim.h)
ofrece concesión, estado, listado y lectura, pero no una función de escritura
ni de liberación de concesión. Su ejemplo compila desde iOS 17 aunque el
README declara un rango mayor. El adaptador de Eagle añade una capacidad
independiente de `sbxready`, concesión acotada, cierre por archivo, tiempos
máximos y el respaldo/Restore de Card y Passcode. Mostrar el botón en iOS
26.1+ no demuestra que FileProvider conceda la ruta; la inspección exacta debe
pasar primero. worse_query tampoco declara acceso a la caché TelephonyUI.
Esta ampliación parcial no añade una restricción a DarkSword.

## Evidencia que falta

Para cada combinación nueva, registrar modelo exacto, build de iOS, IPA/build
de Eagle y resultados separados de Prepare, Apply, lectura posterior, efecto
visible, Restore y reinicios. El primer reporte de un fallo debe incluir el
informe de diagnóstico creado manualmente desde Access o Compatibilidad.
No hay prueba física de las rutas 16.x ni del nuevo renderer 26 en esta rama.
En iOS 16, RemoteCall comprueba antes de crear puertos de excepción que el
contexto local pueda firmar punteros PAC, igual que la ruta posterior; un
fallo termina esa función antes de tocar SpringBoard. Esta comprobación no
demuestra que todas las firmas remotas posteriores vayan a funcionar.

Las puertas estrictas preexistentes de PAC y limpieza EXC_GUARD siguen rojas
en los laboratorios de fallo inyectado; el caso histórico de Passcode sin
copia verificable no puede reconstruir con certeza bytes perdidos antes del
registro actual. Restore repone la imagen guardada, que puede ser un tema
anterior y no la apariencia de fábrica. Los nuevos intentos 16.x conservan
su etiqueta experimental.
Estos resultados son independientes de la admisión por versión y se registran
en [la matriz de estabilidad 103](experiments/eagle-build-103-test-matrix-2026-12-15.md)
y el [análisis de EXC_GUARD](experiments/eagle-exc-guard-strict-gate-2026-12-19.md).

## Verificación de esta rama

La matriz de Prepare pública y de laboratorio pasó 70/70 casos. La ejecución
completa más reciente de la suite registró **426/429** verificadores aprobados,
con ocho exclusiones declaradas. Una expectativa estática quedó desactualizada
al separar la capacidad de Wallet y Passcode; dos verificadores agotaron el
tiempo esperando el primer arranque del simulador iOS 26.5. Se ajustó esa
expectativa y el tiempo de espera del arranque; la repetición específica pasó
**3/3**. Esto no convierte las puertas estrictas de PAC, EXC_GUARD o Passcode
histórico en verdes. El pin de fuente nativa para la comprobación PAC de iOS 16
se registró por bloque en una ronda anterior y pasó su repetición específica.
También pasaron los contratos nativos extraídos de iOS 26 para staging, Restore
de etiquetas duplicadas, conservación de vistas originales y fallos de lectura.
La compilación Release para iPhoneOS, `arm64e`, sin firma terminó correctamente
tras los avisos y textos finales de Restore. También pasaron las pruebas
dirigidas de recuperación de Styles, entrada de Passcode Restore, traducciones
y galería Card. La puerta estricta del caso histórico de Passcode sigue con
salida 2: la copia de una imagen temática no demuestra fábrica. Ninguna de
estas pruebas acredita instalación, efecto visible ni Restore físico de las
rutas nuevas. Otra compilación Release pasó después de la contención de
PosterBoard; el binario compilado no contiene componentes ejecutables Lara.
No se generó un IPA.

### Verificación posterior del corte de estabilidad

La revisión posterior `e1764384` dejó de reemplazar un descriptor de
PosterBoard cuando un UUID nuevo encuentra el destino ocupado, incluso si
era un enlace colgante. Los ensayos host de colisión, preferencias, staging
y bloqueo de importaciones pasaron. Esta protección no resuelve un cambio
concurrente posterior al `lstat`, ni el borrado por ruta durante un fallo o
Restore; esos casos permanecen en laboratorios aislados. El mensaje de
instalación fallida ya no afirma que la colección quedó intacta cuando Eagle
no pudo comprobarlo.

El informe de soporte ahora cruza la versión del renderer con la admisión de
Prepare: iPhone18/iPad17 con MIE en 26.0 y un sistema 26.0.2 ya no aparecen
como «versión admitida», mientras iOS 16 puede intentar Prepare sin prometer
un efecto visible del candidato nativo. La matriz siguió pasando **70/70**. La compilación Release sin
firma de build 103 terminó en `arm64e`; la app compilada pasó la guarda
de ausencia de componentes ejecutables Lara. El checkout visual de Claude no
presentó diferencias posteriores al snapshot ya integrado.

La nueva ejecución aislada de `verify_release_suite.py` registró **429/430**
verificadores aprobados y ocho exclusiones. El único fallo fue una igualdad
textual con un error histórico de Lara, no una ejecución de fondos en
simulador. Tras sustituirla por comprobaciones de mensajes actuales y de
ejecución, el reintento pasó **1/1**. Los 430 registros de la primera pasada
y el registro del reintento existen en carpetas de ejecución distintas. Ocho
verificadores de PosterBoard, builder, colección de fondos, Passcode, Dock y
archivos de temas ya
no requieren el historial Git de Lara. Sus fixtures host/simulador y pruebas
de mutaciones también pasaron tras la suite, sin cambiar código de la app.
El inventario actual aún encuentra 81 verificadores con referencias históricas
`lara/` y consultas a Git; son deuda de mantenimiento, no dependencias
ejecutables. Ninguna de estas
comprobaciones prueba Apply/Restore visible en un dispositivo o cierra las
puertas estrictas de PAC, EXC_GUARD y Passcode histórico. No se generó IPA.

Las tres puertas estrictas se repitieron después de este corte y siguen
bloqueadas: PAC `--production-gate` terminó con código 2 por dos excepciones
pendientes y 14 traspasos de PC/LR sin firma verificable; EXC_GUARD
`--require-clean` terminó con código 1 por cuatro fallos de limpieza reproducidos
tanto en modo normal como con sanitizadores; Passcode histórico
`--production-gate` terminó con código 2 porque una instalación antigua sin
su registro original no puede demostrar bytes de fábrica. No se alteraron
estos gates para obtener un resultado verde artificial.

Antes de un IPA de prueba general faltan cerrar las puertas estrictas de
propiedad de excepciones PAC, observación de limpieza EXC_GUARD y el caso
histórico de Passcode anterior al diario de respaldo. En este último caso,
los bytes originales ya perdidos no pueden inferirse de forma segura. La
independencia de ejecución respecto de Lara está comprobada, pero la
[independencia de mantenimiento del código nativo](architecture/eagle-lara-exit-2026-12-15.md)
y los proveedores parciales alternativos siguen pendientes. La ruta
experimental PosterBoard requiere además un Restore que no pueda borrar otros
descriptores; la contención actual evita ofrecer un Apply sin esa garantía.

### Revisión posterior de compatibilidad y recuperación

Una revisión independiente de las pantallas y la admisión no encontró otra
restricción general que se pueda quitar: Prepare ya deja intentar el rango
del motor, y Dock, Island y Custom Media disponen de rutas separadas para
26.0–26.0.1. Volvieron a pasar 70/70 casos de Prepare, la comprobación pasiva
de iOS 26 y la identidad de SpringBoard. Battery Aura y algunas recetas
clásicas siguen limitadas por sus propias superficies o por Restore aún no
verificado; abrirlas solo en la interfaz no añadiría una ruta funcional.

El catálogo Dock pasó 5.504 casos independientes y rechazó tres mutaciones
del decodificador sin consultar un commit de Lara. El diagnóstico de
PosterBoard ya no anuncia una eliminación concreta cuando su Restore solo
devuelve sin error: el aviso indica expresamente que el UUID y el efecto
visible no se comprobaron. Pasaron sus pruebas en Swift 5 y 6, las traducciones
EN/ES/ZH/RU/VI y una nueva compilación Release iPhoneOS `arm64e` sin firma.
El binario de esa compilación pasó la comprobación de ausencia de componentes
ejecutables Lara. No se generó IPA.

El laboratorio PAC S1 `experiment/eagle-pac-s1-preimage-2026-12-20`
(`18452b1e`) modeló captura previa, dueño de excepción y fallos por etapa:
13 abortos pendientes, 22 salidas inciertas en cuarentena y tres traspasos
simulados, sin PC/LR crudos. El laboratorio EXC_GUARD
`experiment/eagle-guard-uncertain-20261220` (`bff63f18`) ejecutó las siete
salidas extraídas de producción en 158 casos con sanitizadores y conservó
el dueño ante limpieza no verificada. Ninguno demuestra una respuesta Mach
segura en un iPhone ni supera las puertas estrictas; ambos permanecen fuera
de producción.

### Seguridad de archivos, medios y mensajes de Restore

Una prueba host reprodujo que un archivo de tema podía escribirse fuera del
destino si ya había un enlace simbólico en el padre, la raíz, una carpeta
interna o el archivo final. La extracción de temas ahora parte del directorio
temporal propio y recorre los componentes mediante descriptores sin seguir
enlaces; publica cada archivo dentro del padre abierto. Los cuatro casos
maliciosos pasaron tras el cambio, al igual que ZIPs válidos, entradas
repetidas, separadores repetidos o `.` inocuos, fallos CRC, límites de tamaño
e importaciones Icon/Passcode. La escritura temporal se cierra con resultado
comprobado antes de publicar el archivo. La
[evidencia del extractor](experiments/eagle-theme-archive-symlink-gate-2026-12-20.md)
separa el fallo original de la corrección. Se retiró el listado diagnóstico
final que reabría el destino por ruta.

La extracción `.tendies` también mostró desvío con enlaces preexistentes. Su
escritura ahora usa directorios abiertos y conserva el streaming, CRC y los
límites de memoria/entradas. Pasaron los ensayos de raíz, carpeta y archivo,
128 MiB de streaming, 4096/4097 entradas, metadatos, instalador y ruta
explícita. La [evidencia Tendies](experiments/eagle-tendies-anchored-extraction-2026-12-20.md)
no habilita la mutación PosterBoard pausada ni demuestra selección/Restore
físicos.

Fotos y videos importados, y los paquetes temporales de fotogramas, se
guardan ahora en carpetas propias dentro de tmp. Las pruebas reprodujeron
que los barridos limitados de la carpeta temporal compartida podían dejar
borradores antiguos detrás de cientos de archivos ajenos. Pasaron foto/GIF,
video, frames Dock/Island, eliminación y limpieza tras fallos. Los borradores
planos de versiones anteriores siguen con limpieza limitada y pueden
persistir hasta que iOS vacíe tmp; esto no afecta la biblioteca guardada.
Véanse las [pruebas de importación](experiments/eagle-custom-media-draft-isolation-2026-12-20.md)
y de [fotogramas](experiments/eagle-frame-draft-isolation-2026-12-20.md).

Aura Studio Restore indica ahora que cubre solo el aura elegida; Battery Aura
Restore informa el número de vistas procesadas y pide comprobar sus colores.
Las llamadas nativas permanecen iguales. Estas correcciones evitan anunciar
una apariencia original que Eagle no ha releído ni comprobado visiblemente.

### Resultado integrado de esta ronda

En `22c614df`, `xcodebuild` Release para iPhoneOS terminó sin firma con un
ejecutable `arm64e` (SHA-256
`d485b1b75b9b8aa93d5e6a0c50a1007cd148378877bdbb7f5e14e37cafabb747`).
La aplicación compilada pasó `verify_no_lara_runtime_dependency.py --app`.
Después, la nueva pasada completa de `verify_release_suite.py` terminó
**431/431 aprobados, ocho exclusiones explícitas**. Los 431 registros existen
en `build/release-95-checks/run-7nvfr7hu`; la primera pasada de esta ronda
se interrumpió para corregir un contrato de prueba de Aura y una regresión
de separadores ZIP y no se cuenta como resultado completo. La rama principal
terminó limpia. No se generó IPA.

Estos resultados no cambian las tres puertas estrictas: el traspaso PAC sin
respuesta verificable, la limpieza EXC_GUARD fallida y los respaldos
históricos de Passcode anteriores al diario siguen pendientes. Tampoco
demuestran que Apply o Restore de una función nueva sea visible en iOS 26,
ni que los proveedores alternativos alcancen un destino exacto en un equipo
firmado. La admisión de Prepare y el resultado físico de cada función deben
registrarse por separado.

### Actualización posterior: Card y Passcode por archivo

La rama `feature/eagle-access-expansion-20261220` (`2c8c8874`) añadió el
candidato hotd0g descrito arriba y en su [contrato técnico](experiments/eagle-hotd0g-card-passcode-2026-12-20.md).
El botón de Card puede sondear archivos fuera del rango de Prepare, y Passcode
puede seleccionar esa ruta cuando DarkSword no está listo. Cada función exige
una comprobación independiente del archivo concreto, copia, lectura posterior
y Restore; no se anuncia Prepare ni acceso a Dock, Island o Aura en iOS 18.7.2+
o 26.0.2+ por ello. El IPA 1.0.7 (103) de esta rama es una **prueba**, no una
actualización general. Su acceso real y efecto visible siguen pendientes de
prueba física por modelo, build y firma.

Las menciones anteriores a «proveedores alternativos pendientes» y «no se
generó IPA» pertenecen a los cortes históricos de esta matriz. Las tres
puertas estrictas anteriores permanecen separadas de este adaptador parcial.
