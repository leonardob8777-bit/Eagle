# Inventario de referencias Lara conservadas en Eagle

Fecha: 15 de diciembre de 2026. Base auditada: `444f04bb` en la rama aislada
`audit/eagle-lara-residual-20261215`.
Inventario actualizado el 20 de diciembre sobre la rama de integración para
incluir la lectura pasiva de originales de Passcode.

## Alcance y resultado

Se buscaron referencias sin distinguir mayúsculas en `EagleSources`, `Config`,
`Eagle.xcodeproj`, `source.json`, `source_nightly.json` y la vista previa. Se
revisaron también los nombres de archivos versionados. No hay un árbol
`lara/`, un módulo `Lara`, `laramgr`, `liblara`, una importación de Lara ni un
archivo de producción con Lara en su nombre. La comprobación de fuentes y
proyecto `verify_no_lara_runtime_dependency.py` pasa. Esa comprobación **no**
demuestra autoría independiente del código nativo ni sustituye la inspección
de un paquete compilado o las pruebas físicas.

No se encontró un módulo o recurso específico de Lara cuya retirada sea a la
vez útil y segura. Los nombres restantes designan datos de usuarios anteriores,
la identidad de actualización, historial diagnóstico o procedencia. Borrarlos
para hacer desaparecer la palabra Lara produciría una regresión medible o
eliminaría atribución veraz.

## Lecturas de compatibilidad que deben conservarse

| Superficie | Referencia de código | Función del nombre antiguo | Riesgo de quitarlo |
| --- | --- | --- | --- |
| Motor y offsets | `EagleAdapters/Preferences/EagleEnginePreferences.m` | Importa claves `lara.*` y `lara.offset.*` como un único estado `eagle.engine.preferences.v1`; el estado Eagle, incluso vacío o malformado, tiene prioridad. | Preparaciones antiguas podrían perder sus offsets o revivir valores después de borrar el estado actual. |
| Idioma | `EagleCore/Localization/EagleLocalization.swift` | Lee `lara.interfaceLanguage` solo si todavía no existe `eagle.interfaceLanguage`. | Cambiaría el idioma escogido durante una actualización. |
| Utilidades | `EagleAdapters/Preferences/EagleUtilityPreferences.swift` | Migra token mostrado y arreglo pendiente de iconos desde `lara.sbx.issuedToken` y `lara.iconThemes.pendingFixup`. El token guardado no concede por sí mismo acceso nativo. | Se perdería el estado previo de estas funciones. |
| Temas de iconos | `EagleAdapters/IconThemes/EagleIconThemePreferences.swift` | Importa selecciones y sustituciones de iconos anteriores sin sobrescribir los valores Eagle actuales. | Se perderían preferencias y se podrían reactivar elecciones ya borradas si se alterara la prioridad. |
| Estilos completos | `EagleAdapters/Styles/EagleActiveStyleStorage.swift` y `EagleStyleWallpaperPathStorage.swift` | Importan selección activa y rutas de fondos desde `lara.completeStyles.*`; los vaciados Eagle son autoritativos. | El estilo anterior desaparecería o volvería después de Restore/clear. |
| Composiciones guardadas | `EagleAdapters/Styles/EagleCompositionStore.swift` | Migra `LaraMatches/Matches.plist` a `EagleMatches` con copia comprobada y sin reemplazar un destino existente. | Desaparecerían composiciones guardadas por usuarios anteriores. |
| Recuperación de estilos | `EagleAdapters/Styles/EagleStyleRecoveryStorage.swift` | Lee y migra `LaraCompleteStyles` en Application Support, incluidos Undo, cambio pendiente y Passcode original; publica los registros juntos. | Restore podría no encontrar los originales o usar un conjunto incompleto. |
| Procedencia de Passcode | `EagleCore/Passcode/EaglePasscodeStyleOriginalPresence.swift` | Comprueba pasivamente si existe un original de Styles en `LaraCompleteStyles` cuando todavía no hay autoridad Eagle. | Apply directo podría adoptar como «original» un dígito tematizado por una instalación anterior. |
| Caché de estilos | `EagleAdapters/Styles/EagleStyleResourceCache.swift` | Importa entradas verificadas desde `LaraCompleteStyles` en Caches solo cuando la entrada Eagle aún no existe y no se ha retirado. | Se perderían recursos antiguos; un cambio de prioridad podría resucitar recursos eliminados. |
| Fuentes guardadas | `EagleAdapters/Fonts/EagleBundledFontCatalog.swift` | Descubre y valida fuentes existentes en `FontRepos/larafonts` y `EmojiRepos/larafonts`; el repositorio actual publica bajo su nombre propio. | El catálogo dejaría de mostrar fuentes y emoji guardados antes. |
| Passcode original | `EagleCore/Passcode/EaglePasscodeBackupLocations.swift` y `EagleServices/Passcode/EaglePasscodeThemeManager.swift` | Permiten leer originales de `.DO-NOT-DELETE-lara/PasscodeThemes` y comparar la disposición exacta antes de Restore. | Se podría perder la única copia del dígito original y fallar una restauración. |
| Temas de iconos heredados | `classes/tweaks/darkboard/IconThemeManager.swift` | Lee `.DO-NOT-DELETE-lara/IconThemes/RawThemes` para importar temas antiguos a Eagle. Esta ruta no se usa para restaurar los PNG originales de un icono. | Quitarla impediría recuperar esos temas guardados en instalaciones anteriores. |
| Historial de logs | `EagleAdapters/Diagnostics/EagleLogFiles.swift` | Incluye hasta dos sesiones antiguas `lara*.log` en informes; Eagle escribe en `eagle.log`. | Un informe de la primera actualización perdería el contexto previo. |

`EagleServices/Diagnostics/EagleDiagnosticLogger.swift` todavía filtra el
prefijo `lara[` de la vista de mensajes. Es una regla de presentación heredada,
no un módulo de ejecución ni una escritura de datos. Suprimir solo ese literal
no cambia la independencia del motor y podría cambiar el ruido visible en
diagnósticos antiguos; no se altera sin una razón funcional.

## Identidad y procedencia

`com.leonardobaptiste.laracustom` aparece dos veces en
`Eagle.xcodeproj/project.pbxproj` y en ambos manifiestos de distribución. Es
la identidad de instalación existente. Cambiarla crearía otra aplicación y
otro contenedor de datos; no es una limpieza interna. Una futura identidad
nueva necesitaría una migración de usuario explícita, con exportación,
importación, verificación de datos y Restore probado en el dispositivo.

`CreditsView.swift` y sus traducciones china, rusa y vietnamita reconocen al
desarrollador principal de Lara. `kexploit/ota.m`, `kexploit/TaskRop/RemoteCall.m`,
`licenses/NOTICE_Cyanide_OTA.md` y `licenses/NOTICE_Pocket_Poster.md` documentan
procedencia o decisiones técnicas heredadas. La vista previa separada también
declara el origen de su interfaz. Se conservan estas referencias mientras
Eagle distribuya código o interfaz derivados. La limpieza de nombres no
convierte el motor nativo en una implementación de procedencia independiente.

Tres coincidencias de búsqueda son palabras que contienen las letras `lara`
por casualidad: `declarations` en `kexploit/darksword.m`, `declaration` en
`kexploit/pe/rc.m` y `declaration` en `EagleCore/PosterBoard/EaglePosterBoardAccess.swift`.
Otras dos son bytes codificados en base64 dentro de la imagen embebida de
`other/EagleWelcomeScene.html`; no son texto de interfaz ni referencia a Lara.
Alterar esa imagen solo para variar los bytes no aporta independencia.

## Puerta para retirar compatibilidad en el futuro

1. Obtener una instalación anterior representativa para cada ruta antigua,
   incluidos originales de Passcode, iconos, estilos, fuentes y composiciones.
   Fijar casos de primera apertura, migración interrumpida, datos dañados,
   limpieza y reapertura en un proceso nuevo.
2. Registrar que la copia Eagle contiene exactamente los datos anteriores y
   que la lectura actual prevalece incluso cuando está vacía. No borrar la
   fuente anterior antes de publicar y verificar la copia; no usar una fuente
   antigua para restaurar datos que el usuario ya eliminó.
3. Probar en dispositivo una actualización **sobre** una instalación previa y
   Restore de cada efecto que conserve originales. Preparación, escritura,
   efecto visible y restauración requieren resultados separados por modelo y
   versión de iOS.
4. Retirar una lectura antigua solo cuando exista un sustituto verificado para
   todos los usuarios alcanzados por esa ruta. Conservar el identificador de
   app para actualizaciones normales y la atribución de cualquier código
   derivado que siga distribuido.

## Comprobaciones ejecutadas

Pasaron la guarda de ausencia de dependencia Lara y sus nueve casos de prueba,
además de los verificadores dirigidos de preferencias de motor, idioma,
utilidades, iconos y estilos; rutas de fondos, almacenamiento de recuperación,
caché de recursos, composiciones, respaldos de Passcode e iconos, catálogo de
fuentes e historial de logs. Se ejecutaron sobre archivos/preferencias aislados
o como verificaciones de fuentes. No se hizo IPA ni prueba física en esta
auditoría.

La guarda `scripts/verify_eagle_lara_residual_surface.py` fija los 30
literales Lara presentes en 19 archivos de producción tras incorporar la
lectura pasiva de procedencia de Passcode. Falla si aparece un
literal nuevo o desaparece una lectura heredada sin actualizar este inventario
y la prueba de migración correspondiente. Ignora coincidencias casuales como
`declarations`. Es una guarda de revisión de fuentes, no un análisis semántico
de escrituras o cadenas construidas en tiempo de ejecución; tampoco acredita
autoría independiente del motor.
