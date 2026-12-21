# Más proyectos públicos para ampliar Eagle — 20 de diciembre de 2026

Rama examinada: `integration/eagle-stability-2026-12-13`, desde `2416184b`.
Esta revisión amplía la [comparación de motores](eagle-engine-alternatives-2026-12-15.md)
y la [matriz comunitaria](../compatibility-community-candidates-2026-12-20.md).
Se revisaron declaraciones, código y licencias de repositorios públicos;
ninguno se ha ejecutado en un dispositivo con Eagle durante esta revisión.

**Actualización posterior:** `feature/eagle-access-expansion-20261220` incorporó
un adaptador hotd0g limitado a los archivos de Card y Passcode. El alcance, la
procedencia y las pruebas pendientes están en
[el contrato integrado](../experiments/eagle-hotd0g-card-passcode-2026-12-20.md).
Las frases de «futuro» y los resultados numéricos de esta encuesta describen
su corte inicial; no son el estado actual del IPA de prueba. DarkSword sigue
siendo la única ruta de Prepare y de los efectos remotos de SpringBoard.

## Decisión de arquitectura

**DarkSword conserva Prepare y todas sus funciones actuales.** Los proyectos
adicionales son candidatos para conceder una capacidad concreta a una función
concreta, por versión, build, firma y destino. Un acceso parcial no puede marcar
`dsready`, `sbxready` o `vfsready` globalmente: esos indicadores habilitan otras
funciones que el nuevo proveedor quizá no puede realizar. Tampoco se cambia
de proveedor a mitad de una sesión DarkSword.

La palabra «compatible» en un README puede significar que se obtuvo un token,
que se transfirió un archivo o que apareció un efecto. Eagle debe registrar
separadamente acceso al destino, lectura inicial, escritura, lectura posterior,
efecto visible y Restore del mismo objeto. Esta distinción importa especialmente
para Card, Passcode y PosterBoard.

## Familias que sí añaden una ruta de acceso

| Familia y fuentes principales | Alcance publicado | Posible función Eagle | Límite comprobado en fuentes |
| --- | --- | --- | --- |
| [AirLift](https://github.com/0xjohnnydev/airlift/blob/main/README.md) / [AirCard-iOS](https://github.com/Mak5er/AirCard-iOS/blob/main/README.md), AirTraffic con emparejamiento y VPN local | AirCard declara Card y Passcode en iOS 18–26.x; `.tendies` en 27.0–27.0.1 y 27.2 beta 1–2. Requiere pairing importado en 18–26 y LocalDevVPN. Raíz MIT en ambos. | Candidato condicionado para Card/Passcode y PosterBoard, después de encontrar lectura no destructiva del destino y Restore propio. | El PoC AirLift recuperó y retiró un **archivo nuevo** de `/var/tmp` en 27.0 build 24A437; eso no demuestra sobrescribir una caché existente. La API pública de AirCard no ofrece lectura/listado del destino final y su éxito de escritura no verifica ese destino. |
| [Geod-MCM-PoC](https://github.com/0xjohnnydev/Geod-MCM-PoC/blob/main/README.md), variante MCM class 12 | Declara iOS 26 y betas 1–4 de iOS 27 para un directorio **fijo** de MobileGestalt. | Diagnóstico de acceso MobileGestalt en versiones fuera de DarkSword. | Su PoC obtiene un token y abre el destino con lectura/escritura; no demuestra aplicar un cambio, observarlo ni restaurarlo. No se encontró una licencia en la raíz revisada: no copiar código. |
| [KAMUI](https://github.com/Asuka4scape-team/kamui-escape/blob/main/README.md), rutas MCM | Declara MobileGestalt y PosterBoard en parte de iOS 26/27. Su ruta class 7 necesita App Group efectivo. MIT. | Continuar el adaptador experimental PosterBoard que Eagle ya tiene. | La ruta class 7 pertenece a la familia de `worse_query`; no es un segundo motor de kernel. El [Reset de KAMUI](https://github.com/Asuka4scape-team/kamui-escape/blob/main/src/PosterBoardVC.m) borra descriptores de los tres proveedores, incluso los originales: Eagle debe conservar su Restore selectivo. |
| [PureKFD v6](https://github.com/Lrdsnow/PureKFD/blob/v6/README.md), [libkfd](https://github.com/felix-pb/kfd/blob/main/README.md) y [Cowabunga](https://github.com/leminlimez/Cowabunga/blob/main/README.md) | KFD/MacDirtyCow/SparseRestore cubren segmentos antiguos, sobre todo iOS 16; PureKFD declara hasta 18.0/18.1 beta 4. SparseRestore en la app requiere pairing y WireGuard. | Referencia para una función de archivo específica en iOS 16 cuando el Prepare experimental no termine. | No abre iOS 26. `libkfd` solo entrega primitivas kernel y depende de modelo, método y offsets; Cowabunga está archivado. [PureKFD tiene licencias por componente](https://github.com/Lrdsnow/PureKFD/blob/v6/LICENSE.yaml), incluso un componente MDC sin licencia identificada. |
| [Nugget/BookRestore](https://github.com/leminlimez/Nugget/releases/tag/v7.0) | Declara MobileGestalt en 18.2–26.1 y 26.2 beta 1. Raíz AGPL-3.0. | Posible flujo **acompañado por Mac/PC**, por ejemplo exportar un ajuste verificable. | Requiere ordenador, Developer Mode y túnel. No es un proveedor que pueda incorporarse sin más al IPA de Eagle. El [PoC bookrestore archivado](https://github.com/jailbreakdotparty/bookrestore) no debe tomarse como implementación funcional. |

La [API de hotd0g](https://github.com/lostfnm/hotd0g/blob/main/poc/hotd0g/Hotd0gShim.h)
y la [ruta `worse_query`](https://github.com/forcequitOS/worse_query/blob/main/README.md)
siguen en la comparación anterior: hotd0g ofrece acceso parcial a rutas móviles,
pero su API pública no entrega escritura ni liberación de concesión; worse_query
exige App Group y enumera destinos concretos. Ninguna concede RemoteCall a
SpringBoard.

La revisión de [`Hotd0gShim.m`](https://github.com/lostfnm/hotd0g/blob/74196365492f8c1132587869b60984aa7f8ab978/poc/hotd0g/Hotd0gShim.m#L185)
sí encontró listado y lectura con `opendir` y `open(O_RDONLY)`, sin mover
archivos. `/var/mobile/Library/Passes/Cards` queda **dentro del rango de rutas
declarado**, pero no aparece como prueba específica del autor. Su concesión
puede recorrer hasta 1,2 millones de inodos durante diez segundos y la API
no expone liberación del token; la lectura no impone por sí sola límite de
tamaño ni `O_NOFOLLOW`. Un piloto Wallet debe aislar la concesión, cerrarla,
acotar entradas y bytes, rechazar enlaces y mapear un fallo de lectura a
«ilegible», nunca a «vacío». No se porta el shim tal cual.

La revisión posterior de [WQ Files 0.9.75](https://github.com/kolbicz/WQFiles/releases/tag/v0.9.75)
aporta una integración pública de **dos proveedores parciales**: declara
`worse_query` para iOS 26 y parte de 27 cuando la firma conserva un App Group,
y `hotd0g` para iOS 15–18 y cuando falta ese App Group o la primera ruta deja
de funcionar. Su [README](https://github.com/kolbicz/WQFiles/blob/main/README.md)
describe pruebas propias de lectura y edición de archivos, respaldo antes de
escribir, comprobación de identidad e informes de fallo. También documenta que
hotd0g puede necesitar un FileProvider carrier en iOS 18/27 y que la conexión
XPC puede fallar aun con firma válida. Su tabla de rutas limita
`/private/var/mobile/Library` en las versiones probadas, y
[Facet #69](https://github.com/huami1314/Facet/issues/69) registra un fallo de
concesión a `/private/var/mobile/Library/Passes/Cards` en iOS 18.7.8 aun
después de conectar con XPC. Es evidencia útil para un adaptador
**por archivo** de Eagle; no demuestra que WQ Files alcance la caché exacta de
Wallet o Passcode, ni entrega RemoteCall, Restore de Eagle o compatibilidad
global. Su implementación es GPL-3.0-or-later y requiere revisión de
procedencia antes de reutilizar código.

La rama local `experiment/eagle-hotd0g-wallet-read-20261220` conserva un
laboratorio separado (`95dfcccd`), fuera del proyecto Xcode. Limita el
listado a 128 entradas, inspecciona solo ocho bytes por imagen PNG, evita
enlaces, libera los handles consumidos y silencia los registros del PoC que
podrían mostrar rutas privadas. Su sintaxis `arm64e` se comprobó; la ruta
Wallet exacta, la clase de token y la retirada efectiva del acceso al liberar
siguen sin prueba física. El laboratorio no modifica la admisión de Eagle.

### Advertencias concretas de las implementaciones

En el commit [`40640c4d`](https://github.com/Mak5er/AirCard-iOS/commit/40640c4d827aeab8d798285b57d24fcf6be070d0),
[`exploit.rs`](https://github.com/Mak5er/AirCard-iOS/blob/40640c4d827aeab8d798285b57d24fcf6be070d0/rust-core/src/exploit.rs#L1338)
de AirCard comprueba archivos preparados en AFC y envía `FileComplete`, pero
sus rutas de escritura por directorio, lote e individual devuelven éxito sin
leer de vuelta el **destino final**. Su snapshot/restauración de
`Books/Sync/Books.plist` protege el mecanismo de transferencia, no los bytes
originales de Wallet, TelephonyUI o PosterBoard. Antes de usar esa familia en
Eagle se necesita una transacción por destino con copia propia y lectura final
real. El mecanismo público de AirLift recupera el archivo nuevo **moviéndolo**:
usarlo para observar una caché Wallet existente retiraría esa caché del lugar.
Por eso ni siquiera sirve como piloto Wallet de solo lectura. El framework
publicado por AirCard declara `arm64`; Eagle construye para `arm64e`, así que
también falta confirmar la compatibilidad de enlace antes de considerarlo.
AirCard copia el archivo de emparejamiento a Documents y habilita intercambio
de archivos: si Eagle adopta un transporte futuro, la credencial requiere
almacenamiento privado protegido y revocación explícita. El código Rust
vendorizado exige inventario de licencia por componente.
[Un reporte de AirCard](https://github.com/Mak5er/AirCard-iOS/issues/9)
mostró además un `.tendies` aparentemente enviado que no apareció en el
selector; el autor marcó una corrección posterior, sin validar el flujo Eagle.

[WorstGestalt](https://github.com/GoldensHQ/worstgestalt/blob/main/README.md)
combina `worse_query` con una estrategia `bad_query` class 13; no es una familia
independiente. Afirma escribir MobileGestalt en iOS 26, guarda respaldo y relee
bytes, y su registro de PosterBoard restaura solo los descriptores instalados.
Es una referencia de diseño GPL-3.0-or-later. **Su afirmación de iOS 26 entra en
tensión con el [README original de `bad_query`](https://github.com/forcequitOS/bad_query/blob/main/README.md),
que lista SystemGroup solo para iOS 27, y con
[Erosion](https://github.com/jailbreakdotparty/Erosion/blob/main/README.md),
que declara MobileGestalt no escribible en iOS 26 por su ruta.** Puede haber
estrategias o builds diferentes; no se puede resolver esa diferencia con una
etiqueta global de versión. Requiere diagnóstico exacto en dispositivo.

## Proyectos útiles como referencia, sin una primitiva nueva

| Proyecto | Qué permite estudiar | Por qué no cuenta como otro motor |
| --- | --- | --- |
| [Erosion](https://github.com/jailbreakdotparty/Erosion/blob/main/README.md), [mond](https://github.com/rooootdev/mond) y [WorkTweaks](https://github.com/madebybabang/WorkTweaks-IOS) | Matrices de funciones, rutas y fallos de MobileGestalt. | Integran `worse_query`, `bad_query` o AirLift existentes; su rango de app no se transfiere a todas las funciones Eagle. |
| [Placard](https://github.com/frs0n/placard), [Pocket-Poster](https://github.com/hoishce/Pocket-Poster) y [WorkPlot](https://github.com/gievano/WorkPlot) | Importación, vista previa y manejo de `.tendies`. | Envoltorios de MCM/`worse_query`/`bad_query`; varios tienen reset amplio de PosterBoard que Eagle no debe adoptar. |
| [WQ Files](https://github.com/kolbicz/WQFiles/blob/main/README.md) | Selección de `worse_query`/`hotd0g`, concesiones parciales, respaldos y lectura posterior por archivo. | Integra los dos proveedores anteriores; su acceso a archivos no constituye Prepare ni RemoteCall de Eagle. |
| [FilzaSlop](https://github.com/0xjohnnydev/FilzaSlop) / [MobileHouseArrest-PoC](https://github.com/0xjohnnydev/MobileHouseArrest-PoC) | Límites de importación, backups y ruta MCM condicionada. | La ruta exige identidad de firma específica y no equivale a instalación habitual de Eagle; no se encontró licencia en la raíz examinada. |

## Encaje con el código de Eagle

1. **PosterBoard:** `EaglePosterBoardAccess` y `EaglePosterBoardAccesses.selected`
   ya permiten elegir el acceso por operación. Mantener recibo de un solo
   descriptor, lectura posterior y Restore selectivo. No importar resets
   globales de otros proyectos. La
   [revisión de la concesión KAMUI](../experiments/eagle-kamui-crash-recovery-2026-12-13.md)
   bloquea una ruta guardada inválida y exige limpieza completa del enlace
   antes de aceptar un contenedor descubierto. El adaptador experimental
   publica además un recibo privado antes de copiar y recupera el destino
   exacto tras un reinicio. Quedan pendientes la prueba firmada en iPhone y
   la carrera entre verificar y borrar un descriptor que cambie a la vez;
   véase la [comparación de PosterBoard](../experiments/posterboard-access-comparison.md).
2. **Wallet:** `EagleWalletCardDiscovery.listEntries` permite un primer piloto
   de solo lectura. Para Apply hace falta enumerar, respaldar, escribir, releer
   el destino y restaurar bytes; `EagleWalletCardAccess.sandboxReady` debe
   depender de una capacidad Wallet específica, no de `sbxready` global.
3. **Passcode:** `EaglePasscodeFileAccess` es la frontera de archivos. El
   proveedor debe cumplir `lstat` y `open(O_NOFOLLOW)` sobre la caché
   TelephonyUI exacta, más el respaldo y Restore actuales. Adaptar el gate
   de `EaglePasscodeScreenAccess` únicamente cuando esa ruta funcione.
4. **MobileGestalt:** Geod-MCM y las estrategias de WorstGestalt merecen un
   diagnóstico aislado del archivo exacto. Un token o `open(O_RDWR)` no es
   Apply; no tocar preferencias ni publicar compatibilidad general por ese
   resultado.
5. **Dock/Island/Aura/Scenes:** sus operaciones actuales necesitan una sesión
   RemoteCall de SpringBoard. Los proveedores de archivo anteriores no aportan
   ese servicio y no deben habilitar sus botones por inferencia.

El contrato mínimo de un proveedor nuevo es: modelo y build de iOS conocidos;
firma/entitlements efectivos; acceso probado a la ruta exacta; lectura íntegra
del original; respaldo durable; escritura; lectura íntegra igual a lo deseado;
efecto visible registrado por separado; Restore con lectura idéntica al
original. En un fallo se retira la disponibilidad de **esa función** y se
conserva el respaldo para diagnóstico. `EagleVerifiedFileTransaction` ya
representa parte de este contrato para operaciones de archivo; hay que
reutilizarlo donde el proveedor entregue semántica equivalente.

### Primera separación aplicada en la rama de integración (estado histórico)

`EagleWalletCardAccess` distingue ahora `canDiscover` de `canMutate`; la segunda
exige además la primera. La pantalla Card usa descubrimiento para buscar y
mostrar tarjetas, y mutación para abrir los controles de edición, aceptar una
foto pendiente, aplicar y restaurar. Si se pierde el acceso de lectura, se
invalida el escaneo anterior; si se pierde la capacidad de mutación, se
cancelan las ediciones pendientes. La ruta de producción liga **ambas** a
`EagleAccessManager.sbxready`, de modo que no cambia la admisión DarkSword.

Passcode agrupa su gate de pantalla y sus operaciones de archivo en
`EaglePasscodeCapability.darkSword(manager:)`, ligadas al mismo manager.
`PasscodeView` observa el `EaglePasscodeThemeManager` entregado por ese acceso;
la ruta productiva conserva la instancia compartida y un manager distinto
recibe una instancia con sus archivos ligados. No se registró otro proveedor.
Un proveedor futuro debe crear y conservar un solo `ScreenAccess` para su
sesión; cambiar únicamente el gate de pantalla sería incorrecto.

El centro de Compatibilidad consulta por separado la capacidad de Passcode y
la capacidad de mutación de Wallet. En esta primera etapa ambas se alimentaban
del mismo Prepare DarkSword; esta separación evita que un futuro lector de Wallet aparezca como
permiso para aplicar temas de Passcode, o viceversa.

Card toma ahora el lector de inventario y una identidad
`{proveedor, generación}` del mismo acceso que entrega los archivos. La vista
descarta escaneos, fotos pendientes y acciones de edición de una generación
anterior aunque `canDiscover` y `canMutate` continúen en `true`; al renovarse
la sesión, borra las filas y vuelve a buscar. El proveedor, lector y archivos
son inmutables dentro de una instancia. Un proveedor nuevo necesitará crear
su propio acceso completo y pasar las pruebas de copia, escritura, lectura
final y Restore antes de activarse. No existe aún un selector de proveedores
Wallet en producción.

Estas fronteras eran preparación **interna**, no una declaración de nuevo
soporte por versión. En este corte AirTraffic y hotd0g permanecían fuera del
IPA y no habilitaban Card o Passcode; véase la actualización posterior al inicio.

## Orden de trabajo propuesto

1. Resolver la carrera de Restore selectivo de PosterBoard antes de probar una
   instalación KAMUI en un dispositivo. Después, comprobar App Group firmado,
   Apply visible y Restore sin afectar descriptores vecinos. El
   [bloqueo actual](../experiments/eagle-posterboard-mutation-pause-2026-12-20.md)
   conserva el diagnóstico y los recibos.
2. Separar en Eagle las capacidades de descubrir y modificar Card/Passcode,
   manteniendo DarkSword como único proveedor activo. Estudiar hotd0g en un
   laboratorio de lectura Wallet después de resolver ciclo de vida del token,
   límites, enlaces y acceso a la ruta exacta.
3. Evaluar AirTraffic para Apply de Card/Passcode únicamente cuando pueda
   respaldar, releer y restaurar la caché activa. No trasladar el «éxito» de
   AirCard como prueba del sistema ni usar su movimiento como lectura.
4. Comparar Geod-MCM y WorstGestalt para MobileGestalt con permiso de código
   claro y tuple exacta de dispositivo/build. Si el acceso es real, diseñar
   una transacción propia antes de exponer Apply.
5. Mantener KFD/MDC/SparseRestore como investigación específica iOS 16–18;
   su integración se prioriza solo si un destino concreto queda fuera de la
   ruta Eagle existente y se demuestra mejora frente al riesgo de regresión.

**Estado de esta revisión:** investigación de proyectos y separación de
capacidades internas. No se incorporó código externo, no se modificó la
selección de motores, no se hicieron pruebas físicas de los candidatos y no se
generó un IPA. La suite de regresión de la rama pasó **428/428** comprobaciones
con ocho exclusiones declaradas. Una compilación Release para iPhoneOS,
`arm64e`, sin firma terminó correctamente después de los cambios nativos de
KAMUI. Esas pruebas no demuestran acceso de hotd0g, AirTraffic o KAMUI en un
dispositivo.

**Revisión posterior de integración:** el resultado 428/428 corresponde a la
ronda de esta investigación. Después se añadieron contratos de sesión para
Wallet/Passcode, diario previo a copia de KAMUI y avisos de las rutas de
Wallpaper. La siguiente ejecución completa registró 426/429; una expectativa
estática quedó antigua tras separar capacidades y dos pruebas agotaron el
tiempo en el primer arranque del simulador iOS 26.5. La repetición de esas tres
pruebas pasó 3/3 tras actualizar la expectativa y dar más tiempo al arranque.
Las puertas estrictas PAC, EXC_GUARD y el caso histórico de Passcode siguen
separadas de esa suite y no se consideran aprobadas.

## Estado integrado posterior a la encuesta

En `feature/eagle-access-expansion-20261220` (`2c8c8874`), Eagle incorporó
hotd0g para sondear **solo** Wallet Card y las cachés de Passcode. Card elige
esa ruta fuera del rango de Prepare; Passcode puede seleccionarla cuando su
ruta DarkSword no está lista. La concesión se limita a los directorios de
entrada y a archivos existentes, conserva una generación de sesión y no marca
`dsready`, `sbxready` ni `vfsready`. Aplicación y Restore conservan copia y
lectura posterior por archivo. Los ensayos locales de transporte, respaldo,
transacción y recuperación pasaron, y se empaquetó un IPA de prueba sin
publicarlo como actualización general.

Esta integración **no prueba** que FileProvider conceda esos destinos en una
versión o firma concreta, ni que Wallet o el teclado muestren el efecto. Tampoco
añade RemoteCall a AirTraffic, hotd0g o worse_query. La importación y Restore
experimentales de PosterBoard siguen pausados por la carrera de borrado
selectivo descrita arriba. Las cifras de pruebas y las frases «fuera del IPA»
de las secciones históricas corresponden al corte inicial de esta encuesta.
