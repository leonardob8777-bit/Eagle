# Acceso alternativo a Card y Passcode — 20 de diciembre de 2026

## Alcance

DarkSword conserva Prepare y las funciones que ya usa Eagle. La ruta nueva
usa hotd0g para **archivos concretos** de Wallet Card y de la caché visual
de Passcode cuando Prepare no está disponible. No concede kernel, VFS global,
RemoteCall ni efectos de SpringBoard: no habilita Island, Dock, Aura o Scenes.
Eagle no cambia `dsready`, `sbxready` ni `vfsready` a partir de este acceso.
Card elige esta ruta solo en dispositivos que la evaluación actual no admite
a Prepare. Passcode permite comprobarla manualmente cuando DarkSword no está
listo; entrar en la pantalla no implica permiso para aplicar.

El usuario elige una carpeta de «En mi iPhone» desde Compatibilidad. Eagle
guarda un bookmark privado y protegido; el transporte comprueba el proveedor
FileProvider y el destino real por separado. Card necesita encontrar y leer
una imagen completa de una tarjeta. Passcode necesita identificar una caché
TelephonyUI completa y leer un PNG original. El permiso, la firma y un nombre
de archivo por sí solos no activan Apply.

Para conceder un directorio de Library, esta adaptación usa el identificador
`LocalStorage fid=<inode>` del proyecto original. Primero prueba `lstat` de
la ruta exacta. Si iOS oculta ese metadato, busca solo los dos directorios
de entrada de Card y Passcode con `fsgetpath`, hasta 1,2 millones de inodos
o 10 segundos. No conserva nombres de otros archivos ni solicita Library
entera; un resultado negativo se puede reintentar tras 30 segundos. Si no
encuentra el directorio, termina con `no-inode`. Un inode conocido tampoco
garantiza que FileProvider emita el permiso en cada versión.

## Límites por función

| Función | Ruta nueva | Verificación antes de escribir | Restauración |
| --- | --- | --- | --- |
| Card | `/private/var/mobile/Library/Passes/Cards` | Directorio, tarjeta e imagen original completos, copia privada duradera, destino existente | Lectura posterior y recuperación del original guardado; efecto visual pendiente de prueba física |
| Passcode | `/private/var/mobile/Library/Caches/TelephonyUI-*` | Caché única y completa, PNG original, copia y recibo existentes de Eagle | Lectura posterior y recuperación por archivo; efecto visual pendiente de prueba física |

Cada operación fija el proveedor y la generación del bookmark. Eagle impide
cambiar la carpeta durante Apply o Restore. Al olvidarla, libera los permisos
del transporte y deja de admitir nuevas operaciones. El transporte limita
rutas, tamaños, enlaces y tipos de archivo y no crea un destino que no existía.
Antes de Apply de un diseño, Card comprueba sin escribir la imagen de la tarjeta
elegida y descarta respuestas tardías si cambia la tarjeta o el proveedor. La
edición de `pass.json` y Restore mantienen sus propios requisitos.
Card conserva una copia Wallet heredada solo si puede leerla y validarla por
completo. Si demuestra que no existe, crea una copia privada con recibo de
integridad sincronizado antes de modificar Wallet. Si la existencia o el
contenido son inciertos, bloquea Apply; no redefine la apariencia actual como
«original» por defecto. Restore vuelve a la ubicación elegida inicialmente.

## Recuperación ante una escritura interrumpida

El transporte escribe los nuevos bytes antes de ajustar el tamaño del archivo
y exige sincronización y lectura posterior. Card y Passcode guardan el original
antes de la primera escritura. Las copias privadas nuevas incluyen un recibo
v2 con la identidad del archivo original; Restore puede reparar un destino de
cero bytes únicamente si el recibo, la copia y el mismo archivo siguen
verificados. Una copia heredada o un recibo v1 permiten Restore ordinario,
pero no autorizan esa reparación excepcional. Si no se puede comprobar la
identidad o la escritura de recuperación, Eagle conserva la copia y reporta
el fallo sin tratar los cero bytes como un estado válido al cual regresar.

Antes de Apply, Passcode compara cada dígito con la lectura obtenida durante
el preflight de todo el grupo; si cambió entre la copia y su turno de escritura,
detiene ese destino. Esto también permite aplicar un tema nuevo sobre otro tema
de Eagle sin confundir la imagen actual con el original guardado. Si el usuario
vuelve a preparar DarkSword después de crear un recibo v2, Apply y Restore
ordinarios siguen usando su acceso anterior y la copia verificada; la
recuperación de cero bytes continúa reservada al archivo con identidad
comprobada por hotd0g.
Si no queda ningún PNG no vacío, el sondeo permite solo Restore cuando los
diez números y todas sus variantes tienen un recibo v2 y copia íntegros,
identidad estable y permiso de escritura comprobado sin modificar bytes.
La falta de una sola de esas pruebas mantiene la caché cerrada. Apply exige
siempre el grupo normal de PNG válidos.

Card y Passcode se pueden abrir sin `dsready` para comprobar esta ruta; sus
botones Apply y Restore siguen sujetos al sondeo y al archivo concreto. Los
otros enlaces de Tweaks conservan el gate de DarkSword.

## Compatibilidad y evidencia

Esta ruta **permite sondear por destino** en versiones que DarkSword no admite,
incluidas iOS 18.7.2+ y 26.1+. No afirma que Card o Passcode funcionen en todas
ellas. El resultado depende también del modelo, build, firma, FileProvider,
archivo exacto y posibilidad de lectura/escritura. El permiso del transporte,
los bytes escritos y el efecto visible son comprobaciones diferentes.
El resumen de soporte y el reporte generado por el usuario incluyen si se
configuró la carpeta y la etapa segura del último sondeo de Card y Passcode;
no incluyen rutas, inodos, bookmarks ni tokens. Esto permite distinguir
`no-inode` de rechazo de permiso al recibir reportes de testers.

El [proyecto original hotd0g](https://github.com/lostfnm/hotd0g) declara un
escape de sandbox para rutas móviles; la [experiencia de Samae](https://github.com/Mikasa-san/Samae)
usa ese tipo de acceso sobre los destinos de Card y Passcode. Eagle conserva
su propia transacción, respaldo y admisión. El [aviso de procedencia](../../EagleSources/licenses/NOTICE_hotd0g.md)
identifica el código incluido y su licencia GPL-3.0. El código nuevo no usa
la ruta blobswap de rooootdev.

## Prueba de dispositivo pendiente

En cada dispositivo registrar modelo, versión y build exactas, firma y método
de instalación. Probar por separado: elección de carpeta, sondeo de Card o
Passcode, copia del original, Apply con lectura posterior, efecto visible,
Restore con lectura posterior y apariencia original. Un fallo de sondeo debe
dejar la función cerrada sin afectar Prepare ni otras funciones.

No se ha validado todavía esta ruta en un iPhone físico con Eagle. Compilar
o pasar pruebas de host no demuestra que `siriactionsd` conceda el destino
en esa combinación de firma y versión.
