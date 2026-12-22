# Política de datos al cambiar la identidad de Eagle

Base de implementación: `9db52df5`. La política es síncrona, solo procesa el
snapshot privado previamente verificado por el importador y no aplica temas,
lee destinos del sistema ni transfiere permisos. La identidad origen queda
documentada como `com.leonardobaptiste.laracustom`; destino:
`app.eagle.personalization`.

## Datos que deben viajar juntos

Dentro de `Library/Application Support`:

- `EagleCustomMedia`: índice `Library.json`, `Assets` y `Thumbnails`.
- `EagleMatches` y `LaraMatches`: composiciones con miniaturas inline.
- `EagleCompleteStyles` y `LaraCompleteStyles`: originales y recibos Undo,
  `LastChange.plist`, `PendingChange.plist`, `OriginalPasscode.plist`, el
  marcador `StorageVersion` y `PasscodeMutationState.json`.
- `Eagle/Guardian`: checkpoints `.guardian`; `Eagle/Scenes.plist`,
  `LastSceneRun.plist` y `PendingScene.plist`.
- `Eagle/IconThemes`: temas sin procesar, procesados y `OriginalIconsBackup`.
- `EaglePasscode/Originals` y `EaglePasscode/OriginalReceipts`.
- `EagleHotd0gCardOriginals`, incluidos `selection-*`, y
  `EagleWalletBackupReceipts`.
- `EagleSystemColor/Baselines` y marcadores ocultos
  `.eagle-complete-styles-legacy-retired.v1` y
  `.eagle-complete-styles-item-*.v1`. Perder esos marcadores puede resucitar
  recursos antiguos que el usuario había eliminado.

En `Documents` existen fuentes importadas `Custom`, catálogos descargados
`FontRepos`/`EmojiRepos`, paquetes `.passthm`, imágenes `Eagle Wallpapers`,
`SavedGestalt.plist` y `SavedGlobalPrefs.plist`. Las dos últimas son copias
originales para restaurar, no caché desechable. Los archivos del usuario que
no son metadatos de Eagle conservan sus bytes sin interpretación.

En `Library/Caches`, `EagleCompleteStyles`/`LaraCompleteStyles` y `EagleGallery`
contienen recursos offline. No contienen los originales locales confirmados
arriba, pero conservarlos evita perder descargas y miniaturas disponibles
sin red. Los drafts de fotos/vídeo son préstamos temporales, no una
biblioteca persistente. El bookmark del carrier no transfiere permiso a la
nueva identidad: se requiere una nueva elección y validación.

## Transformación controlada

`portablePreferences` conserva valores del dominio persistente de la app,
excluye estado runtime, offsets y tokens de acceso, y cambia solo referencias
que empiezan exactamente por la raíz del contenedor origen. Admite los alias
`/var` y `/private/var`, incluidos URL `file:`. Nunca sustituye rutas de otras
apps ni `/var/mobile/Library`. Los bloques `Data` quedan opacos salvo
`customfonts`, cuyo JSON tiene campos `path` absolutos conocidos. Si no se
remapean antes de abrir el nuevo catálogo de fuentes, su `load()` filtraría
los paths antiguos como inexistentes y los volvería a guardar.

Los snapshots Undo y Guardian solo cambian campos estructurados de ruta.
Las imágenes y demás datos binarios permanecen idénticos. Guardian no usa
NSKeyedArchive: es un plist con `snapshotPayload` (otro plist), su digest y
un manifest. Antes de cambiarlo se verifican digest y manifest; después solo
se actualiza metadata y el digest de ese payload previamente verificado.
Un recibo corrupto nunca se convierte en una copia confiable.

Los recibos Wallet cuyo `path` apunta al original privado del contenedor
verifican tamaño y SHA-256 del archivo copiado antes de remapear ese campo
y el nombre del recibo, que es SHA-256 de la ruta. Los originales `.backup`
no se reescriben. `sourcePath` y `sourceIdentity` externos se conservan; si
una identidad de origen perteneciera al propio contenedor antiguo se rechaza
la importación porque el nuevo inode no puede heredar esa identidad.

Los recibos de backups externos se conservan sin editar y pueden contarse con
`externalWalletReferenceCount`. Su original sigue fuera del contenedor y no
se copia ni se afirma verificado. El usuario debe conservar la instalación
origen hasta completar la validación física de la nueva.

## Límites explícitos

Los archivos de recuperación grandes sin referencia a la raíz antigua se
escanean por chunks y permanecen exactamente iguales. Solo los metadatos que
requieren una transformación se decodifican, hasta 256 MiB; superar ese límite
rechaza el import sin borrar los archivos fuente. No se omiten copias para
informar éxito parcial como migración completa. Los destinos de sistema de
los snapshots existentes normalmente no pertenecen al contenedor de Eagle.

## Verificación

`verify_eagle_migration_data_policy.py` compila el código productivo con
Swift 5, aislamiento MainActor, concurrencia completa y avisos como errores.
El fixture utiliza árboles de archivos reales y cubre favoritos, JSON de
fuentes, alias de rutas, exclusión de runtime, bytes binarios opacos,
original Wallet + recibo v2, referencia externa, Guardian con manifest,
rechazo de hashes corruptos, identidad que no puede transferirse y enlace
simbólico de directorio. No se creó IPA ni se ejecutó en un iPhone.
