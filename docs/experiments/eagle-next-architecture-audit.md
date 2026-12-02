# Eagle: auditoría de arquitectura antes de Custom Media y Card Gallery

Fecha: 2026-12-02. Esta auditoría cubre F1–F3 del plan: identificar la base,
comparar funcionalidad y dependencias, y revisar seguridad, estabilidad y
compatibilidad. Las pruebas citadas se ejecutaron en Mac, sin instalar ni
ejecutar efectos en un iPhone. Un build genérico no demuestra un efecto físico.

## F1. Ramas, identidad y alcance de la independización

| Referencia | Commit auditado | Estado |
| --- | --- | --- |
| Estable: `origin/main`, checkout `Eagle-Compatibility` (`compat/engine-supported`) | `318b9c9b2aadaf584e23fd540a1a03d2736a43c2` | El checkout tiene `scripts/prepare_private_wallpapers.py` sin seguimiento; no forma parte del commit auditado. |
| Experimental: `independence/integration` | `1b846504d288a92c33a958752afccf4a7addfe26` | Limpio al iniciar esta auditoría. Integra el trabajo previo de `independence/app` y `independence/engine`; ambos checkouts originales se conservan. |
| Trabajo nuevo: `feature/eagle-custom-media-gallery`, checkout `Eagle-Next-Integration` | Creada desde `1b84650` | Contiene esta auditoría y las primeras implementaciones F4–F7 descritas en [la especificación técnica](eagle-custom-media-card-spec.md). |

La comparación `git diff --find-renames=50% origin/main...independence/integration`
abarca 973 rutas y 49 968 líneas añadidas frente a 16 495 eliminadas. El volumen
incluye el traslado de `lara/` a `EagleSources/` y de `lara.xcodeproj` a
`Eagle.xcodeproj`; no equivale a sustituir el motor nativo. En esa comparación,
`kexploit/pe/rc.m` conserva 99 % de similitud, `kexploit/offsets.m` 93 %
(principalmente migración de preferencias) y las bibliotecas binarias
`libgrabkernel2.dylib`/`libxpf.dylib` son idénticas. La matriz de versiones de
`funcs/isunsupported.swift` es funcionalmente la misma en ambas ramas. El
bundle ID sigue siendo `com.leonardobaptiste.laracustom`, conservando el canal
de actualización y los datos de la app instalada
([proyecto](../../Eagle.xcodeproj/project.pbxproj), línea 549).

La independencia es **alta en composición de producto y servicios Swift,
parcial en gestión del acceso, y baja en primitivas nativas**. La rama experimental
ya separó modelos, catálogos, importación, servicios, pantallas y coordinadores
en `EagleCore`, `EagleServices` y `EagleAdapters`. Prepare usa
`EaglePrepareStartCoordinator`, `EaglePrepareRunCoordinator`,
`EagleDarkSwordPrepareEngine` y un almacén de sesión RemoteCall. Sin embargo,
`EagleAccessManager` conserva la fachada para llamadas heredadas y el único
motor de Prepare completo sigue siendo DarkSword. Los ejecutores de Island y
Dock siguen llamando al código nativo de `kexploit/pe/rc.m` mediante RemoteCall
([Island](../../EagleSources/EagleAdapters/Access/EagleIslandGalleryExecutor.swift),
[Dock](../../EagleSources/EagleAdapters/Access/EagleDockGalleryExecutor.swift)).
La procedencia Lara y su AGPL-3.0 permanecen; el nombre nuevo del target no
cambia esa procedencia. El [handoff histórico](eagle-independence-handoff.md)
y el [progreso de integración](eagle-independence-progress.md) documentan la
extracción por partes.

## F2. Funciones, paridad y regresiones

| Área | Estable | Experimental y evidencia | Límite |
| --- | --- | --- | --- |
| Prepare, VFS, sandbox y RemoteCall | Flujo heredado en `laramgr`, con guardias de compatibilidad, exclusión y cuarentena. | Coordinadores Eagle con la misma secuencia nativa y una sola sesión gestionada; el verificador de Prepare pasó 28 escenarios simulados, frente a 6 del verificador estable. | No se ejecutó DarkSword en hardware durante esta auditoría. |
| Island y Dock Gallery, Aura | Catálogos, importación y aplicación remota existentes. | Modelos y puertos Eagle conservan las llamadas nativas; el resultado se acepta solo tras comprobar PID, salud de transporte y código de retorno. | El congelamiento físico de Island/Aura sigue sin causa confirmada. |
| Wallpapers `.tendies` | Instalación original vinculada a la pantalla. | `EagleTendiesPackage` separa ZIP y descriptores; `TendiesInstaller` comprueba acceso y revierte solo destinos creados por el intento. | Kamui y `worse_query` son experimentos de wallpaper, no motores generales de Prepare. |
| Passcode, Wallet, archivos, fuentes, Styles y otras pantallas | Funciones existentes. | Se trasladaron a servicios y adaptadores Eagle preservando flujos, rutas y preferencias de actualización; existen verificadores focalizados en el historial de integración. | La equivalencia física completa de cada función no está demostrada por la suite local. |

El reporte de dispositivo del [10 de noviembre](eagle-device-feedback-20261110.md)
registra que en un iPhone 16 Pro (`iPhone17,1`), iOS 18.6.2 (`22G100`), el
Prepare experimental pareció rápido, pero Island Gallery y el primer Island
Aura podían congelar el teléfono hasta reinicio. No había informe de crash,
panic o watchdog coincidente en el inventario accesible. No se ha identificado
la causa ni se debe declarar resuelta. El log sí demostró otro defecto: Restore
de Island devolvía `0` con PID y transporte sanos, pero el antiguo gate pedía
el bit de Apply y lo rechazaba. La integración auditada ya acepta exactamente
`0` para Restore y exige el bit para Apply
([Island](../../EagleSources/EagleAdapters/Access/EagleIslandGalleryExecutor.swift),
línea 275; [Dock](../../EagleSources/EagleAdapters/Access/EagleDockGalleryExecutor.swift),
línea 202). Su validación física posterior sigue pendiente.

El verificador `verify_gallery_restore_result.py` fallaba antes de esta rama de
trabajo porque buscaba los ejecutores en las vistas antiguas. Se actualizó
únicamente la ruta fuente a `EagleAdapters/Access/Eagle{Island,Dock}GalleryExecutor.swift`.
Después pasó **56 casos con el gate de producción**: Restore cero, flags de
Apply, PID cambiado, canal enfermo, timeout y cuarentena. La falla inicial era
de mantenimiento del test, no una prueba de fallo del código actual.

## F3. Seguridad, estabilidad y compatibilidad iOS 26

### Acceso y transporte

- En ambas ramas, `isunsupported.swift` rechaza hardware MIE (`iPhone18,*`,
  `iPad17,*`), iOS 18.7.2+, iOS 26.0.2+ y rangos desconocidos. iOS 26.0/26.0.1
  admite **intentar Prepare** en hardware elegible; la etiqueta `supported`
  de esa matriz no acredita cada efecto. Las 50 comprobaciones de matrices
  pública y de laboratorio pasaron en ambas ramas, al igual que el guardia de
  punteros de kernel.
- La integración serializa reemplazo/teardown de RemoteCall, usa generaciones
  para descartar callbacks tardíos y bloquea reintentos tras timeout o limpieza
  fallida ([sesión](../../EagleSources/EagleAdapters/Access/EagleRemoteCallSessionStore.swift),
  [coordinador](../../EagleSources/EagleAdapters/Access/EagleRemoteCallFreshSessionCoordinator.swift)).
  La sesión nativa no se cancela con el timeout: permanece la cuarentena hasta
  reiniciar la app. Los verificadores de sesión, preparación fresca y ciclo de
  segundo plano pasaron con transporte simulado. El build aún advierte capturas
  `RemoteCall`/almacén no `Sendable` en workers; Swift 5.0 no impone aislamiento
  completo. Antes de ampliar efectos remotos, revisar esas capturas y validar
  la secuencia de cierre en hardware.
- Los ejecutores de Island/Dock rechazan Xcode debugger, sesión no preparada,
  PID de SpringBoard diferente, salud perdida y timeout. Un retorno de Restore
  solo se publica tras su verificación. Estas guardias reducen falsos éxitos,
  pero una llamada a API privada de SpringBoard puede congelar o reiniciar el
  dispositivo antes de devolver un resultado.

### Datos, paquetes y recuperación

- Los catálogos Island fijan URL HTTPS, esquema, IDs, tamaños y SHA-256;
  paquetes y fotogramas se comprueban antes de activar el caché. Dock valida
  tamaño y SHA-256 y restringe IDs a un componente de ruta. El lector ZIP
  comprueba límites, compresión y CRC. Pasaron `verify_theme_archive_extractor.py`
  (incluye traversal, CRC y entrada malformada), `verify_tendies_installer.py`
  (incluye reversión selectiva) y `verify_posterboard_safety.py`. La migración
  atómica de preferencias del motor pasó pruebas de identidad y concurrencia.
- Hay un riesgo **compartido y aún abierto de consumo de recursos**: Dock usa
  `URLSession.data(for:)` y solo comprueba el máximo de 30 MiB después de
  recibir el cuerpo ([descarga](../../EagleSources/EagleCore/DockGallery/EagleDockGalleryPackageDownloader.swift),
  línea 21); la vista previa y el paquete Island miden el archivo temporal al
  terminar la descarga. Esas rutas de transporte eran idénticas en la estable
  (`R100` en el diff), así que no explican por sí solas una regresión de la
  independización. `.tendies` admite 120 MiB comprimidos, hasta 1,2 GiB
  expandidos en total y 256 MiB por entrada; la extracción forma `Data` por
  entrada ([paquete](../../EagleSources/EagleCore/Wallpapers/EagleTendiesPackage.swift),
  [ZIP](../../EagleSources/EagleCore/Archives/EagleZIPArchive.swift)). Conviene
  medir memoria/espacio y usar límites de recepción o extracción incremental
  antes de ampliar los medios importados.
- `Config/Eagle.entitlements` es byte a byte idéntico al
  `Config/lara.entitlements` estable; `scripts/build_ipa.sh` lo usa al firmar la
  copia empaquetada. El archivo en `EagleSources/other` no es el usado por ese
  script. Las capacidades privilegiadas heredadas hacen especialmente
  importante preservar el gate de dispositivo, lectura de destino y restauración
  selectiva. El build unsigned comprueba compilación, no firma válida ni acceso.

### La diferencia real de iOS 26.0

La rama estable y la experimental usan el mismo gate de Prepare y los mismos
offsets nativos para iOS 26. La UI/aplicador estable ya limita Island Gallery
y Dock Gallery a iOS 17/18; la integración conserva ese límite en los ejecutores
([Island](../../EagleSources/EagleAdapters/Access/EagleIslandGalleryExecutor.swift),
línea 99; [Dock](../../EagleSources/EagleAdapters/Access/EagleDockGalleryExecutor.swift),
línea 92), y [Aura](../../EagleSources/EagleCore/AuraStudio/EagleAuraStudioRequestAdmission.swift)
también lo rechaza. Por ello, una queja de “no funciona en iOS 26.0” puede
describir Prepare admitido pero Island/Dock/Aura indisponibles por diseño.
No hay en este diff una corrección de las superficies SpringBoard iOS 26 ni
evidencia para atribuir a la extracción de Lara un fallo general de 26.0.
`Eagle-IOS26-Lab` contiene trabajo local **sin commit** dirigido exclusivamente
a iPhone 14 Pro (`iPhone15,2`) con iOS 26.0 RC build `23A340`; se preservó y no
se fusionó. Su matriz privada y sus sondas no constituyen validación física.

## Gates ejecutados y decisión

| Gate local, 2026-12-02 | Estable | Experimental / rama nueva |
| --- | --- | --- |
| Matriz Prepare pública/lab | 50/50 | 50/50 |
| Guardias de puntero | Pass | Pass |
| Prepare con primitivas simuladas | 6 escenarios | 28 escenarios; warnings `Sendable` |
| Sesión RemoteCall, preparación fresca y background | No repetidos en esta auditoría | Pass |
| ZIP, Tendies, PosterBoard, preferencias del motor | No repetidos en esta auditoría | Pass |
| Resultado Gallery Restore | Sin verificador equivalente en checkout estable | Falló por ruta vieja; corregida la ruta en la rama nueva, 56/56 |
| Build genérico iOS Debug sin firma | Exit 0 con warnings de actor y nullability | Exit 0 con warnings de actor, `Sendable` y nullability |

La **mejor base de desarrollo es `independence/integration`**, preservada como
original y copiada a `feature/eagle-custom-media-gallery`. Ya contiene
fronteras Eagle funcionales y defensas de sesión, paquetes y restauración que
sería costoso y arriesgado reconstruir. La conclusión es para continuar con
F4–F7 en código y simulación; no certifica la instalación experimental, la
solución del congelamiento Island ni compatibilidad de medios vivos con iOS 26.
La siguiente validación de dispositivo debe registrar modelo/build exactos,
instalación, inicio, Prepare, operación aislada, efecto visible, lectura del
destino y Restore, cada resultado por separado, antes de ampliar soporte o
publicar.
