# Wallpaper: conexión mediante la sesión preparada de lara

## Alcance

La galería `.tendies` y el creador de fondos animados existentes pueden capturar
un proveedor de PosterBoard de lara cuando la ruta seleccionada es fullPrepare
y el kernel, perfil, VFS y sandbox de esa misma sesión están preparados.
No se modifica el código de los adaptadores DarkSword, Kamui ni worse_query.
Las mutaciones Kamui/worse_query siguen pausadas.

`EaglePosterBoardAccesses.selected` se resuelve únicamente en MainActor. El
proveedor captura máquina/build y generación nativa antes de pasar al worker.
Cada comprobación, publicación y restauración reserva esa generación y vuelve
a verificar perfil/VFS. La prueba real de acceso normal a archivos en el destino
acredita el sandbox efectivo; una bandera `sbxready` por sí sola no permite
publicar un fondo.

## Publicación y Restore

- Se descubre el contenedor mediante su metadata `com.apple.PosterBoard`; no se
  utiliza un App Group, el ID guardado ni la ruta `.Trash` del escritor legacy.
- Sólo se admiten los tres proveedores ya reconocidos por el parser y el almacén
  `61/Extensions/<proveedor>/descriptors` si sus directorios reales existen.
  No se inventa un destino alternativo en una versión nueva de iOS.
- Un scratch propio tiene recibo previo, identidad fijada, escritura y lectura
  en el destino, y luego se conserva en la cuarentena privada de Eagle.
- Se valida el descriptor y su copia completa mediante inventario y SHA-256 en
  streaming. Se rechazan enlaces, archivos especiales, exceso de tamaño y
  cambios de archivo/directorio durante el inventario.
- El recibo durable contiene máquina/build, generación de origen, UUID,
  componentes de ruta, dispositivo/inodo/tipo, inventario y estado de operación.
  La intención se sincroniza antes de un movimiento exclusivo `RENAME_EXCL`.
- El UUID nuevo nunca reemplaza un destino existente. El resultado se acepta
  sólo tras comprobar el mismo objeto abierto y sus bytes, y confirmar que su
  entrada de directorio conserva esa identidad.
- Restore mueve sólo el objeto registrado a una carpeta privada de recuperación
  de Eagle. Comprueba de nuevo identidad y contenido después del movimiento y
  conserva los archivos; no ejecuta borrado recursivo.
- Si una carrera mueve un objeto ajeno, intenta devolverlo sin reemplazar nada.
  Si no puede, conserva tanto el objeto movido como el destino ocupado y deja
  el recibo en `recoveryRequired`; no anuncia Restore correcto.
- Las intenciones permiten recuperar una interrupción antes/después de publicar
  y antes/después de poner en cuarentena. Un índice pequeño sólo sirve a la UI;
  Restore siempre relee el recibo completo y verifica la propiedad en el worker.

Los mensajes distinguen la copia/lectura de archivos del resultado visible en
Fondos. Las preferencias globales de refresco legacy no se escriben por la ruta
lara; el usuario abre Fondos mediante el mecanismo de lanzamiento ya existente,
que usa `LSApplicationWorkspace` en Eagle y no el transporte de kernel DS.

## Verificaciones locales

- `verify_lara_posterboard.py`: core real, archivos temporales, scratch,
  publicación y restauración, colisión, intercambio ajeno, devolución ocupada,
  interrupciones, vínculos, recibos inválidos y generación/perfil/lease perdido.
- `verify_lara_posterboard_adapter.py`: selector/adaptador reales con snapshots
  simulados y pruebas de aislamiento MainActor→worker; confirma que los cuerpos
  de los adaptadores existentes permanecen idénticos a HEAD.
- `verify_wallpaper_gallery_access.py`: guardas de GalleryStore, espera del picker
  y ruta lara sin requisitos de instalación de App Group.
- `verify_animated_wallpaper_installer.py`: comportamiento legacy conservado,
  captura del proveedor lara, prueba de acceso y limpieza del borrador de vídeo.
- `verify_posterboard_diagnostics.py`: diagnóstico y orden de Restore, propagación
  de fallos y pausa conservada para Kamui/worse_query (Swift 5 y 6).
- `verify_wallpaper_route_notices.py`: avisos existentes y prioridad de la pausa.
- `verify_posterboard_writer.py` y `verify_posterboard_experiment_route.py`: ruta
  legacy y matrices anteriores conservadas.

Los casos de lógica/actor se compilan con concurrencia estricta y warnings como
errores. Sólo usan archivos propios temporales y transportes nativos simulados.
El agente de esta integración no compiló la app ni generó IPA. Posteriormente,
el root completó la compilación conjunta Release de las fuentes actuales con
override 127 y firma desactivada: `BUILD SUCCEEDED`. No se empaquetó IPA.
Registro: `/private/tmp/eagle-lara-connections-final-build.log`.

Una revisión independiente de Store, Access, Writer, composición y UI no encontró
defectos críticos dentro de ese alcance; `verify_lara_posterboard.py` volvió a
pasar con archivos temporales y concurrencia estricta. La revisión y compilación
no verifican los recursos ni el resultado visible de PosterBoard en el teléfono.

## Pendiente en los teléfonos

Comprobar acceso real a los recursos actuales de PosterBoard, importación visible
desde Galería y Crear, y Restore visible después de relanzar Eagle y preparar una
sesión nueva. La verificación local de bytes y propiedad no sustituye esa prueba.
Los contenidos retirados se conservan en `Application Support/EagleLaraPosterBoard`
para recuperación; esta ruta no hace limpieza automática de esas copias.
