# App Decrypt: staging fuera de Documents

La ruta anterior creaba la copia de la app (`.tmp_...`) y el IPA provisional
(`.export_...ipa`) dentro de `Documents/Decrypted`. Eagle tiene habilitados
`UIFileSharingEnabled` y `LSSupportsOpeningDocumentsInPlace`; por ello otros
clientes pueden editar Documents durante la exportación. El `O_NOFOLLOW` del
escritor nativo protege el archivo final de una llamada, pero no los
directorios padre ni el árbol que recorre el archivador.

Ahora `EagleDecryptTemporaryExport.prepareLocations` coloca ambos temporales
preferentemente en `Library/Application Support/EagleDecryptStaging`. Antes de
copiar, crea la raíz, comprueba con `lstat` que sea un directorio real y exige
que su `realpath` esté fuera del `realpath` de Documents. Exige también
establecer y leer la exclusión de backup. Si Application Support no está
disponible o no se puede preparar con esa propiedad, emplea el `temporaryDirectory`
privado del contenedor y comprueba igualmente con `lstat` y `realpath` su raíz
de staging.
Esta vía conserva la exportación en contenedores reubicados donde falle el
atributo de backup. Si tampoco puede preparar la ruta temporal, falla antes de
copiar. La copia instalada sigue intacta y el IPA completado sigue
publicándose en `Documents/Decrypted` con el nombre habitual.

Para publicar, Eagle abre el staging privado, Documents y `Decrypted` por
descriptor. La fuente debe ser un archivo regular con un solo enlace; la
apertura no se bloquea ante una tubería FIFO sustituida. En el caso habitual
del mismo volumen, ejecuta `fsync` sobre el
ZIP completo y lo mueve al nombre visible con `renameatx_np(RENAME_EXCL)`:
no necesita otra copia del IPA. Si el sistema responde `EXDEV`, crea un
archivo oculto exclusivo `.export_<UUID>-<UUID>.ipa` dentro de `Decrypted`,
copia el ZIP en bloques de 256 KiB, ejecuta `fsync`, lee el oculto de nuevo,
comprueba tamaño y SHA-256, confirma el cierre sin error y solo entonces usa
`renameatx_np(RENAME_EXCL)` dentro del directorio abierto para darle el nombre
visible. Si ya existe ese nombre, añade un UUID sin reemplazar el IPA ajeno.
Un error de copia, verificación o publicación elimina solo el archivo oculto
identificado como propio. Así, un cambio de volumen entre Application Support
o tmp y Documents no expone un IPA final parcialmente copiado.

El directorio temporal del sistema no entra en backups y puede ser purgado por
iOS. Una interrupción de la exportación en esa vía puede perder el trabajo
provisional; no se publica entonces un IPA incompleto. No hay prueba física de
LiveContainer ni de un fallo real al fijar `isExcludedFromBackup`; la prueba
inyecta una raíz de Application Support insegura para recorrer y un padre
enlazado a Documents para recorrer y verificar la alternativa temporal. Si
también la ruta temporal resuelve dentro de Documents, la exportación se
rechaza antes de copiar.

Referencia de almacenamiento: [Apple, File System Basics](https://developer.apple.com/library/content/documentation/FileManagement/Conceptual/FileSystemProgrammingGuide/FileSystemOverview/FileSystemOverview.html).

Los `.tmp_...` y `.export_...ipa` de versiones anteriores que ya estén en
Documents no se borran automáticamente desde la ruta nueva: la limpieza
anterior comprobaba el tipo con `lstat` y después borraba por nombre en una
carpeta editable externamente. La función que borraba esos nombres sin lease
se retiró; una futura migración necesita identidad anclada.
Los archivos antiguos pueden ocupar espacio hasta que haya una limpieza
segura; ningún IPA terminado entra en esa limpieza.
El staging privado nuevo crea un archivo `.session_<UUID>.lock` por proceso,
con un bloqueo `fcntl` retenido durante toda su vida. Publica ese nombre solo
si su inode sigue siendo el del descriptor bloqueado y vuelve a comprobarlo
al reutilizarlo. El lease registra el PID del creador. Al iniciar otra
exportación, Eagle intenta limpiar solamente las sesiones con un lease válido,
sin bloqueo activo y cuyo PID ya no existe. Omite la sesión propia, las sesiones
activas y los restos antiguos sin lease. Si el almacenamiento privado no admite
el bloqueo o `fsync` del lease, conserva la ruta de exportación y desactiva la
limpieza automática para ese intento. Un cierre abrupto libera el bloqueo del
kernel y permite retirar el trabajo huérfano en el siguiente intento. Si la
limpieza falla, conserva el lease para poder reintentar. Dos procesos pueden
exportar en paralelo: el bloqueo no cubre toda la raíz. La limpieza se limita
a Application Support o tmp privados; tmp también puede ser purgado por iOS.
Si tmp desaparece y se recrea mientras Eagle sigue abierto, conserva el
descriptor antiguo y exporta desde la ruta nueva sin limpieza automática.
La limpieza enumera y borra en relación con el descriptor del directorio
abierto; mueve cada candidato a un nombre privado antes de recorrerlo. Los
enlaces simbólicos dentro de una carpeta temporal se eliminan como enlaces,
sin seguir su destino.
La limpieza se despacha en una cola de utilidad, separada de la exportación.
Cada pasada admite como máximo 20 000 entradas enumeradas, medio segundo de
trabajo medido con reloj monótono y 64 niveles de directorios. Si se agota el
presupuesto o falla una lectura, conserva el lease para reintentar los restos
huérfanos; una pasada puede haber borrado ya parte de ese trabajo interrumpido.
El IPA en curso puede seguir exportándose. Una
carpeta demasiado grande o profunda puede permanecer sin limpieza automática
y requerir intervención manual. El límite temporal es cooperativo: una llamada
de sistema bloqueada puede tardar más de medio segundo.
Cada intento normal elimina sus propios temporales al terminar.
Un cierre abrupto durante la publicación nueva también puede dejar un
`.export_<UUID>-<UUID>.ipa` oculto en Documents; al estar allí, ese archivo
podría entrar en un backup hasta que se retire manualmente.

Para liberar ese espacio manualmente: cierre Eagle, abra sus archivos
compartidos en Archivos o Finder y, dentro de `Documents/Decrypted`, elimine
solo carpetas ocultas `.tmp_<UUID>` o `.tmp_<UUID>-<UUID>` y archivos ocultos
`.export_<UUID>.ipa` o `.export_<UUID>-<UUID>.ipa` que reconozca como
temporales de una exportación interrumpida. Si el gestor no los muestra, no es
necesario actuar; una limpieza automática futura deberá
anclar la identidad de cada entrada. Conserve todos los IPA terminados con
nombres de apps, como `Demo.ipa`.

`verify_app_decrypt_access.py` compila los servicios reales en macOS, copia
un bundle de prueba, crea un ZIP con el archivador de Eagle, lo publica en
Documents mediante el publicador por descriptor y lee su ejecutable desde el
IPA final. Simula una interrupción después del primer bloque y comprueba que
no aparece un nombre visible ni queda el oculto, además de verificar una
colisión con un IPA previo. Fuerza la vía de copia para cubrir el comportamiento
de `EXDEV` sin necesitar otro volumen. Comprueba que la vía rápida conserva el
inode del ZIP completo y que una fuente FIFO o con enlace duro se rechaza
sin publicar. Comprueba que la raíz de
Application Support se excluye de backup, un enlace simbólico en esa raíz se
rechaza, la alternativa temporal también puede producir un IPA legible y un
padre enlazado a Documents no se admite como ruta privada. Un temporal antiguo
en Documents permanece intacto. El fixture lanza dos procesos reales: mientras
uno exporta, el otro no borra su trabajo; tras finalizar el primero, limpia
sus dos temporales. También sustituye el nombre del lease mientras el dueño
sigue vivo y comprueba que el trabajo permanece; una prueba concurrente cambia
enlaces simbólicos durante la limpieza y conserva un archivo fuera del staging.
Con un fallo de lease inyectado en ambas raíces privadas, la exportación sigue
produciendo un ZIP legible y la vista omite la limpieza automática. El fixture
también purga y recrea tmp en el mismo proceso: el siguiente ZIP se publica sin
un lease nuevo. Como reproducción del límite, un segundo proceso vivo pierde
su trabajo si otro escritor mueve su lease y coloca uno falso con PID muerto.
También comprueba que una raíz que excede el presupuesto conserva su intento,
que un archivo disperso de 512 MiB y un enlace a un archivo externo se limpian
sin leer el contenido ni tocar el destino, que un error de permisos conserva
lease e intento para reintentar, y que un árbol de 65 niveles no desborda la
recursión.

Límite: abrir y comprobar directorios por descriptor impide que una sustitución
posterior de su ruta desvíe la copia y el renombrado. Sin embargo, un cliente
con acceso concurrente a Files podría sustituir el nombre oculto entre la
verificación de identidad y el `renameatx_np`; la identidad se vuelve a
comprobar después, pero el intervalo no es atómico. El staging privado también
conserva una pequeña carrera entre `lstat`/`realpath` y operaciones posteriores
frente a otro proceso con permiso en el contenedor. Una prueba local y un
build no demuestran el efecto en un iPhone ni validan la exportación de una app
real.

Esta limpieza presupone procesos cooperativos en el staging privado. Un
escritor que controla esa carpeta puede falsificar el PID del lease o cambiar
sus nombres. La comprobación de inode seguida por `unlinkat` no es atómica;
la cuarentena limita el borrado al directorio abierto y evita seguir enlaces,
pero no garantiza la identidad del último nombre frente a un escritor que
compite dentro de la misma carpeta. Un cierre durante la limpieza puede dejar
un `.eagle_prune_...` privado sin eliminar; se prioriza conservar datos ante
una identidad incierta.
