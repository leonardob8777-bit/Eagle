# Lara: efectos, estado de la adaptación

Este documento conserva el alcance del artefacto 126. El estado posterior de
selección de dispositivos, conexiones de archivos y Wallpaper está en
[estado-conexion-lara.md](estado-conexion-lara.md). Las fuentes actuales ya
pasaron compilación conjunta Release sin firma, con override 127; no se ha
generado otro IPA. El proveedor visual de SpringBoard para lara sigue pendiente.

## Resultado que ya se ha recibido

El usuario aportó dos vídeos de Eagle (125) que muestran **Device prepared**:
`iPhone17,2 / 24B156` y `iPhone19,3 / 24A446`. Es confirmación visual del flujo
Prepare 2b. No se han recibido los nuevos diagnósticos internos de esas sesiones.
El usuario también confirma que Card funciona con lara; no especifica en cuál
(o cuáles) de los dispositivos lo probó. El flujo de Card queda intacto.

## Alcance implementable con el transporte actual

El motor integrado de lara es de datos: kernel R/W, archivos y sandbox.
`LaraKRW/krw_bridge.m` devuelve false en `ds_supports_kcall()` y la entrada se
identifica como data-only. No ofrece un proveedor visual de SpringBoard.

Dock Gallery, Island Gallery y Aura en Eagle usan una sesión de SpringBoard y
el renderer `eagle_set_aura_studio`. Sus imágenes y fotogramas son contenido
para capas de UI; no son archivos del sistema que `vfs_overwritefile` pueda
sustituir para crear el mismo efecto. La copia local `lara-f2` tampoco contiene
un renderer Aura/Island basado en archivos que se pueda conectar.

Fuentes que describen la frontera real:

- `EagleAdapters/Access/EagleDockGalleryExecutor.swift`: sesión fresca,
  identidad/PID y operación exclusiva antes del renderer nativo.
- `EagleAdapters/Access/EagleIslandGalleryExecutor.swift`: el mismo transporte
  y verificación para Island.
- `EagleAdapters/Access/EagleAuraStudioAccess.swift`: la sesión posee RemoteCall
  y Apply/Restore se ejecutan a través de él.
- `EagleCore/AuraStudio/EagleAuraStudioResultConsumption.swift`: se exige
  resultado nativo verificado antes de guardar o retirar la identidad activa.
- `EagleCore/Features/EagleSpringBoardEffectIdentity.swift`: los renderers
  existentes no admiten iOS 27.

La adaptación de esas tres interfaces sigue incompleta: falta una implementación
lara que dibuje el efecto, lo restaure y permita verificar el resultado. No se
han ampliado sus permisos ni la lista de versiones por el mero éxito de Prepare.
Las vistas ahora explican, sólo cuando la sesión seleccionada es lara, que esos
efectos aún están en vista previa. Conservan la prioridad de los bloqueos de
seguridad y la admisión de los motores existentes.

## Ruta real de archivos del Dock

Hay una función distinta que sí se puede adaptar: **Hide Dock background** y
su restauración. `EagleDockRecipes` utiliza exactamente los dos archivos
`dockDark.materialrecipe` y `dockLight.materialrecipe` de CoreMaterial.framework.
No crea galerías, imágenes nuevas, halos ni animaciones.

La nueva admisión reconoce la ruta candidata lara registrada, pero exige el
proveedor preparado coincidente y kernel, perfil, VFS y sandbox verificados
antes de ejecutar la transacción. Los archivos reales del dispositivo deben
pasar las comprobaciones de esquema y tamaño del código existente antes de
escribir; el soporte de esos recursos en iOS 27 sigue pendiente de prueba física.

Se reutilizan originales persistentes asociados a máquina/build, reemplazos del
mismo tamaño, lectura posterior de ambos archivos y restauración ante fallos.
El acceso nativo se reserva para la transacción completa, incluida la reversión,
para que otra preparación no pueda sustituir el transporte entre los archivos.
Los cambios de contenido pasan por el manager y el shim de lara, sin recurrir a
VFS o RemoteCall de DarkSword.

El respring ofrecido usa el flujo WebKit ya existente de Eagle; no llama al motor
DarkSword. Esta revisión no establece que ese método de refresco funcione en
cada versión de iOS 27. El objetivo de la prueba física es comprobar tanto el
cambio visible como su restauración, además de la verificación de bytes.

## Pendiente

- Probar ocultar y restaurar el fondo del Dock en las dos parejas exactas.
- Disponer de un proveedor visual de lara con Apply/Restore y verificación para
  Dock Gallery, Island Gallery y Aura.
- Las otras funciones de ocultar Island y la modificación de columnas del Dock
  no forman parte de este cambio.

## Comprobaciones de la ruta de archivos

- `scripts/verify_dock_recipe_controller.py`: 25 escenarios, incluidos lara
  completamente preparado, perfil/VFS/sandbox incompletos, proveedor distinto,
  ruta kernel-only, backend no registrado y reserva nativa ocupada.
- `scripts/verify_dock_recipes.py`: 13 escenarios con archivos temporales
  reales para esquema, copias, escritura, lectura posterior y reversión.
- `scripts/verify_dock_background_safety.py`: la ruta no crea ni usa una sesión
  de SpringBoard.
- Revisión de sintaxis de las vistas modificadas y `git diff --check`: PASS.

Estas comprobaciones no acreditan que los recursos CoreMaterial de iOS 27 sean
compatibles ni que el fondo haya cambiado en los teléfonos. Esa verificación
requiere la prueba física de ocultación y restauración.

## Artefacto de prueba 126

- `build/Eagle-Test-Lara-Dock-Background-126.ipa`, Eagle 1.0.8 (126).
- SHA-256: `807f55f7073bfe80aa7bfcb462ae7000560b2c29375fd48ba213c3139b52309b`.
- Release **BUILD SUCCEEDED**; arquitectura arm64e, empaquetado, firma ad hoc y
  comprobación de independencia del runtime de lara externa: PASS.
- La compilación conserva los avisos anteriores; no añade avisos del cambio.
- Los 141 archivos protegidos de motores y Card coinciden con el estado previo
  a esta fase. Los 717 archivos de código coinciden con la instantánea tomada
  antes de compilar. El IPA 125 permanece disponible.
- La única nueva función que este IPA permite intentar con lara es ocultar y
  restaurar el fondo del Dock. **No habilita Dock Gallery, Island Gallery ni
  Aura**; la petición completa de efectos sigue pendiente.

Prueba: preparar Eagle, abrir Hide Island & Dock Background y probar Hide Dock
background. Verificar el cambio visible tras el refresco del sistema ofrecido
por la app; después volver a preparar si la sesión se cerró y restaurar el Dock.
Si los recursos reales fallan la validación, conservar el diagnóstico y las
copias originales. Compartir el Diagnostic report de cada dispositivo para
identificar la fase concreta; todavía no hay resultado físico del build 126.
