# Passcode: propuesta de respaldo compartido para operaciones nuevas

Estado: **diseño en espera, sin preseed de producción**. Base `d334edcf`, rama
`experiment/eagle-passcode-provenance-design-2026-12-15`. No se generó IPA ni
se probó un dispositivo.

## Problema comprobado

`CompleteStylesView.swift` toma una instantánea de los dígitos, la conserva
en `OriginalPasscode.plist` y luego aplica el tema de Styles. El gestor directo
`EaglePasscodeThemeManager.backupIfNeeded` guarda su primera copia solo cuando
alguien usa Apply directo. Si Styles se aplicó antes, esa primera copia puede
contener los bytes del **tema**, y el Restore directo vuelve a ellos. El
[laboratorio de cruce](eagle-passcode-style-crossflow-lab-2026-12-15.md) lo
reproduce. Los recibos actuales de Passcode verifican integridad de una copia
nueva, pero no prueban que sus bytes sean de fábrica. La interfaz ya describe
el Restore directo como restauración de imágenes guardadas.

No basta con mirar si existe `OriginalPasscode.plist`: su ausencia no descarta
un tema histórico, y su presencia puede quedar tras un fallo de limpieza. La
lectura de `LastChange` o `PendingChange` para resolver esto cargaría también
datos de Card y fondos potencialmente grandes. La reparación de limpieza de
Styles (`d774aea4`, `672641d0`) ya comunica el estado incierto cuando no
puede verificar la retirada del registro; no se debe convertir ese estado en
una autorización para capturar los bytes actuales como originales.

## Ruta incremental propuesta

Preparar una copia directa verificable de **cada ruta de dígito que Styles
vaya a tocar**, antes del primer write del sistema. Reutilizar
`EaglePasscodeThemeManager`, `EaglePasscodeBackupLocations` y el recibo de
ruta/tamaño/SHA256 que ya usa Apply directo; no crear otro almacén de imágenes
ni cambiar el motor. El significado del respaldo será «imagen anterior
guardada», sin atribuirle procedencia de fábrica.

1. Mantener `EaglePasscodeOperationGate` durante toda la operación. Obtener
   `CompletePasscodeStyleEngine.snapshot()` y la selección de originales
   mediante `originalDataForStyleSnapshot`, como ocurre hoy en las **dos**
   entradas de Styles (`CompleteStylesView.swift`, aproximadamente líneas 629
   y 905).
2. Hacer que `CompletePasscodeOriginalStore.saveIfNeeded` devuelva el mapa
   efectivo que acaba de verificar: para una ruta ya guardada, prevalece su
   primer respaldo; para una variante nueva, usa los bytes anteriores a este
   Style. Esto evita volver a decodificar el plist y evita tomar como base los
   bytes de un tema Styles previo cuando el registro todavía conserva una
   imagen anterior.
3. Añadir al gestor directo una operación acotada, por ejemplo
   `ensureSavedImageForStyles(targetPath:currentData:savedData:)`. Para cada
   ruta: exigir que los bytes actuales aún coincidan con `currentData` de la
   instantánea; validar la ruta, el tamaño y cualquier copia/recibo existente;
   conservar las copias Eagle/Lara válidas; si falta la copia directa,
   publicar el recibo exigible y la copia atómica de `savedData`, y releer
   ambas. Un recibo válido previo con copia perdida solo permite reconstruir
   bytes cuyo hash coincida. Un recibo dañado o un conflicto de ranura bloquea
   la operación antes del efecto. Si ya existe una copia directa válida que
   difiere del registro Styles histórico, conservar ambas autoridades y
   registrar el conflicto; reescribir cualquiera de ellas cambiaría el
   comportamiento de Restore de usuarios actuales.
4. Exigir que todas las rutas seleccionadas pasen esa preparación y que el
   registro Styles y Undo puedan guardarse **antes** de invocar
   `CompletePasscodeStyleEngine.apply`. Si alguna falla, no escribir dígitos.
   Las copias directas ya publicadas pueden permanecer: son respaldos de
   imágenes leídas antes de cualquier write de Styles.
5. Mantener los Restore actuales. El Restore directo vuelve a su copia
   verificada; el de Styles mantiene su propio registro y la nueva comprobación
   de limpieza. Ningún paso debe convertir automáticamente una copia histórica
   sin recibo en una copia «de fábrica».

### Invariantes para la implementación

- No se toca un dígito hasta que **todas** sus rutas tienen copia directa
  recuperable, registro Styles verificado y Undo preparado.
- No se sustituye una copia directa existente ni un recibo válido por los
  bytes actuales. Si la copia conocida está dañada, se detiene la fase
  Passcode antes del write.
- Se usa la ruta exacta como identidad. El mapeo heredado de `/` a `_` puede
  colisionar; un recibo de otra ruta no es autorización.
- Una variante que aparece después de un tema anterior puede guardar su
  estado previo, pero ese estado tampoco demuestra origen de fábrica.
- Los fallos después de escribir mantienen la recuperación y el rollback
  actuales; las copias y recibos publicados antes del efecto no se eliminan
  automáticamente.

## Costo y compatibilidad

El respaldo directo añade como máximo una copia por ruta nueva, de hasta
8 MiB, además del registro Styles que ya existe. Antes de integrar, medir el
espacio disponible y comprobar el límite total para todas las variantes; la
operación debe fallar antes del primer write si no puede completar los
respaldos. Devolver el mapa de `saveIfNeeded` permite compartir los `Data`
ya decodificados durante el preflight y evita abrir `LastChange` o
`PendingChange` solo para este cruce. La creación de archivos puede avanzar
por ruta y liberar temporales con `autoreleasepool`.

No migrar ni reescribir copias Lara o Eagle antiguas. Si una copia directa
anterior existe, conservar su lectura y Restore. Si el registro Styles
histórico está ausente, los bytes anteriores a un Style nuevo siguen siendo
un **estado previo**, no un original de fábrica; Eagle no puede deducir la
historia que falta. El recibo actual protege contra corrupción accidental,
no contra un proceso que altera juntos copia, recibo y preferencias. La marca
en `UserDefaults` tampoco da garantía de persistencia tras una pérdida de
energía; el diseño debe conservar el bloqueo ante recibo/estado incoherente.

Esta ruta no cambia `Prepare`, la matriz de modelos, el motor ni el ejecutor
de efectos. La confirmación física de Aura en iOS 18.6.2 y el reporte sin
modelo exacto de Prepare en iOS 26 no prueban Passcode en esos dispositivos.

## Pruebas exigidas antes de integrar código

1. Fixture con el gestor real: primer Style y luego Apply directo; Restore
   directo debe devolver los bytes previos al Style, no los del tema.
2. Registro Styles anterior con original distinto del dígito tematizado y
   ausencia de copia directa: se siembra el original guardado; una variante
   nueva conserva su propio estado previo sin llamarlo «fábrica».
3. Copias directas y recibos existentes (incluido Lara sin recibo), recibo
   inválido, copia perdida, nombre de ruta colisionado, symlink y archivo
   alterado con igual tamaño: preservar o rechazar según la ruta actual, sin
   reemplazar un respaldo existente.
4. Inyectar fallo de publicación, falta de espacio, relanzamiento tras cada
   paso, y write parcial: ningún dígito se toca antes del preflight completo;
   tras un write parcial se conserva rollback y Restore. Probar varias rutas
   por dígito y los diez dígitos.
5. Comprobar que Card y fondos conservan sus flujos, que los dos botones de
   Styles ejecutan el mismo preflight, y que Apply/Restore directos en el
   iPhone 16 Pro con iOS 18.6.2 siguen comportándose como antes. Registrar
   por separado Apply/Restore de Styles Passcode en un dispositivo físico.

No se propone abrir Passcode a nuevas versiones de iOS con este cambio.

## Decisión de esta revisión

No se integró la preparación obligatoria de copias directas. El registro
`OriginalPasscode.plist` admite hasta 1 GiB y el caché puede incluir muchas
variantes de hasta 8 MiB. Copiar cada original de Styles a `EaglePasscode/Originals`
puede duplicar hasta cerca de 1 GiB de datos, agotar espacio y impedir Styles
en dispositivos donde hoy funciona. Una comprobación previa de espacio evita
una escritura de dígitos sin Undo, pero no elimina esa regresión de
disponibilidad ni hace atómicos los dos almacenes. Un fallo después de guardar
el registro de Styles también puede dejar respaldos locales sin haber escrito
un dígito. El cruce Styles → Apply directo permanece reproducible y la vista
Passcode debe seguir describiendo Restore como regreso a imágenes guardadas.

Se separó una mejora segura: Styles relee todas las rutas contra su snapshot
antes del primer write. Esto detecta cambios durante la preparación, pero un
proceso externo aún puede cambiar el caché entre la última lectura y el write;
Eagle no tiene un bloqueo exclusivo sobre esos archivos del sistema. Una
solución de respaldo compartido necesita otro diseño de almacenamiento que
evite duplicar imágenes y preserve la recuperación histórica. Ese rediseño
requiere pruebas de migración y dispositivo antes de cambiar el flujo estable.
