# Retiro duradero del caché Lara al vaciar Estilos

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-style-cache-clear-marker-2026-12-14`, desde `07927499`.
No cambia el motor, la compatibilidad ni los recursos de recuperación.

## Fallo reproducido antes del cambio

Un proceso con `CacheDefaults.dropWrites = true` ejecutó `clear()` y obtuvo
éxito. En ese proceso `legacyCleared` evitó leer el caché antiguo, pero
`UserDefaults` no guardó `eagle.completeStyles.cacheMigration.cleared`. Un
segundo proceso, con el mismo directorio y preferencias, volvió a importar el
payload de `Caches/LaraCompleteStyles`. El fixture de dos procesos pasó en la
fuente base `07927499` solo cuando esperaba ese renacimiento. Por tanto, el
marcador de preferencias y el estado en memoria no bastaban para que Vaciar
descargas sobreviviera a un reinicio.

## Cambio

`clear()` crea primero un archivo vacío
`.eagle-complete-styles-legacy-retired.v1` en el directorio que Foundation
resuelve para `Application Support` del usuario. En iOS esta ubicación está
debajo de `Library/Application Support`, separada del directorio `Caches` que
el sistema puede purgar. El código usa la URL del sistema; no fija el UUID de
la app ni asume una ruta física de un dispositivo de prueba. El fixture
inyecta un `ApplicationSupport` descartable.

En una instalación fresca, si `Application Support` todavía no existe, la
lectura del marcador devuelve `absent` y permite la importación Lara normal.
Si el directorio existe pero es inseguro o ilegible, devuelve `blocked`: la
importación antigua se suspende y `clear()` no declara éxito. Una vez que la
ruta vuelve a ser legible, la importación no tratada puede continuar.

La creación usa `openat` con `O_CREAT | O_EXCL | O_NOFOLLOW`, permisos `0600`,
comprueba archivo regular, tamaño cero, enlace único e identidad entre el
descriptor y el nombre; sincroniza el descriptor y el directorio antes de
retirar las entradas actuales. Si el directorio aún no existe, se crea con
`mkdirat` y se sincroniza su padre. Una segunda llamada reabre y sincroniza
el marcador existente. Si alguna apertura, verificación o sincronización
falla, `clear()` devuelve `false` **antes de borrar** y la vista ya muestra el
aviso de limpieza incompleta introducido en `07927499`.

El marcador solo impide la importación diferida desde
`Caches/LaraCompleteStyles`; no bloquea `store()`, los recursos Eagle
existentes ni nuevas descargas. Un marcador inseguro o ilegible impide esa
importación, sin seguir symlinks ni modificar su destino. Cuando una versión
anterior dejó el valor global de `UserDefaults`, el primer lookup que lo ve
intenta instalar el marcador duradero una vez por instancia.

## Comprobaciones y límites

`python3 scripts/verify_style_resource_cache.py` usa la fuente real del
adaptador y un caché Lara congelado. Pasan los casos de migración, vecinos,
fallos de escritura y dos procesos. El proceso que descarta la escritura de
preferencias ahora comprueba que el siguiente proceso no reimporte ninguno
de los dos recursos antiguos y sí pueda guardar una descarga nueva. Otros
casos fuerzan un symlink como marcador y deniegan temporalmente la creación
en Application Support; otro caso sustituye el propio directorio por un
symlink. `clear()` informa fallo, conserva la descarga actual
y permite reintentar cuando la ruta vuelve a ser segura. El fixture también
verifica que una preferencia global antigua se traduzca en marcador, que una
instalación sin `Application Support` todavía importe el caché Lara y que un
directorio inaccesible bloquee la importación hasta recuperarse.

No hay ejecución física de iOS ni prueba de pérdida de energía. `fsync` y el
readback de identidad son la garantía local que puede comprobar este gate;
no prueban el comportamiento de almacenamiento de cada dispositivo. Una
instalación antigua cuyo `UserDefaults` global ya se perdió antes de ejecutar
esta versión no puede reconstruir que el usuario vació descargas: el marcador
se escribe a partir de un nuevo `clear()` o del valor antiguo todavía
presente. `remove(url)` sigue usando su marca individual de preferencias;
este cambio cubre el borrado global, no la retirada individual.

La compilación Release iOS sin firma con `ARCHS=arm64e` terminó en
`BUILD SUCCEEDED` y el ejecutable resultó Mach-O arm64e. Quedaron 33
advertencias de aislamiento existentes en `EagleDarkSwordPrepareEngine.swift`.
Pasaron también `verify_active_style_storage.py`,
`verify_style_recovery_storage.py` y `verify_style_descriptor_removal.py`.

Para comprobar el riesgo específico de plataforma se instaló una app de
prueba temporal, ajena a Eagle, en un simulador **iPhone 17 Pro con iOS 26.5**
creado solo para esta prueba. `FileManager` resolvió Application Support a
`.../Library/Application Support`. La app abrió el padre con
`O_DIRECTORY | O_NOFOLLOW`, creó Application Support con `mkdirat`, creó un
archivo vacío con `openat(O_CREAT | O_EXCL | O_NOFOLLOW)` y registró:
`parent_fsync=0 errno=0`, `file_fsync=0 errno=0`, `dir_fsync=0 errno=0`.
El simulador temporal se borró después. Esto comprueba que esas llamadas
funcionan en **ese runtime de simulador**; no equivale a ejecutar Eagle en
iOS 26.0 ni a un ensayo físico.
