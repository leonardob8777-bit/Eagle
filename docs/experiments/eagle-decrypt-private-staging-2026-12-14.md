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
copiar. La limpieza automática de huérfanos opera solo en la raíz privada
elegida. La copia instalada sigue intacta y el IPA completado sigue
publicándose en `Documents/Decrypted` con el nombre habitual.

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
carpeta editable externamente. Se conserva la función de limpieza para una
futura migración con identidad anclada, pero no se invoca desde la exportación.
Los archivos antiguos pueden ocupar espacio hasta que haya una limpieza
segura; ningún IPA terminado entra en esa limpieza.

Para liberar ese espacio manualmente: cierre Eagle, abra sus archivos
compartidos en Archivos o Finder y, dentro de `Documents/Decrypted`, elimine
solo carpetas ocultas `.tmp_<UUID>` o `.tmp_<UUID>-<UUID>` y archivos ocultos
`.export_<UUID>.ipa` o `.export_<UUID>-<UUID>.ipa` que reconozca como
temporales antiguos. Si el gestor no
los muestra, no es necesario actuar; una limpieza automática futura deberá
anclar la identidad de cada entrada. Conserve todos los IPA terminados con
nombres de apps, como `Demo.ipa`.

`verify_app_decrypt_access.py` compila los servicios reales en macOS, copia
un bundle de prueba, crea un ZIP con el archivador de Eagle, lo mueve a
Documents y lee su ejecutable desde el IPA final. Comprueba que la raíz de
Application Support se excluye de backup, un enlace simbólico en esa raíz se
rechaza, la alternativa temporal también puede producir un IPA legible y un
padre enlazado a Documents no se admite como ruta privada. Un temporal antiguo
en Documents permanece intacto. El fixture también verifica que la vista usa
esas rutas y no invoca la limpieza compartida.

Límite: la publicación final sigue usando la ruta de Documents elegida por
el usuario. Un cambio concurrente de sus directorios padre puede desplazar
esa publicación; esta revisión reduce la exposición durante la copia y el
archivado, pero no convierte la publicación pública en una transacción
anclada por descriptor. Una prueba local y un build no demuestran el efecto
en un iPhone ni validan la exportación de una app real. La comprobación `lstat`
de la raíz y las operaciones posteriores no son atómicas frente a un actor con
permiso para sustituir rutas dentro del contenedor local; esa carrera exige
operaciones ancladas a descriptores antes de considerarse eliminada.
