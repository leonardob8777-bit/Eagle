# Integración visual de Eagle — 15 de diciembre de 2026

Origen: cambios sin commit de `feature/eagle-card-gallery` en
`/Users/leonardobaptiste/Documents/Codex/Eagle-Card-Gallery`, basados en
`3fd52853`. Se preservó un snapshot de su diff y archivos nuevos en
`/Users/leonardobaptiste/.codex/worktrees/eagle-claude-visual-20261215/snapshot/`.
La integración se hizo en una rama separada desde `3dd049e7`; el checkout
original no se modificó.
Una comprobación posterior confirmó que el checkout visual todavía apunta a
`3fd52853`, su diff conserva SHA-256
`d991808e97c3e2c581b1db3234f12b5c4b08ff476ce0260663c24a5fd46b2bd`
y sus 12 archivos nuevos coinciden byte por byte con el snapshot. No hay un
cambio visual posterior en ese checkout pendiente de incorporar.

## Incluido

- Barra flotante visual para iPhone anterior a iOS 26, con barra del sistema
  en iPad e iOS 26. Se conservaron la reconstrucción diferida de idioma y
  las pestañas existentes.
- Superficies `eagleGlass` en los controles visuales y `glassEffect` del
  sistema en iOS 26. Antes de iOS 26 se usa material público de SwiftUI.
- Cuadrícula de la colección Dock con selección y desplazamiento a la vista
  previa, sin modificar Apply ni Restore.
- Presentación compacta del botón de reporte Prepare. Comparte el mismo
  diagnóstico y conserva Crear, Compartir y el estado de error.
- Traducción nueva de «Join the channel» en chino, ruso y vietnamita,
  manteniendo las claves anteriores para otras vistas.

## Excluido por estabilidad o derechos

- El catálogo Card remoto del snapshot apunta a `chrome-fang` y `blur-star`,
  derivados de pines de Pinterest. `docs/card-themes/README.md` reconoce que
  aún no hay permiso de los autores. No se incluyen imágenes, catálogo remoto
  ni un cargador que pueda ofrecerlos. Los diez temas locales siguen visibles.
- La implementación inicial de `EagleGlass.swift` usaba clases privadas de
  Core Animation, KVC y `unsafeBitCast` de IMP. Se sustituyó por material y
  efectos públicos para evitar un fallo de ABI o una excepción al abrir la UI.
- La versión visual antigua de Custom Media eliminaba la lista guardada y
  duplicaba el estado. Se conserva el flujo actual de importar, Apply, Restore
  y reutilizar medios.
- La propuesta de `EagleNotificationMorph` eliminaba el efecto dinámico
  existente. Su nueva tarjeta oscura también era incompatible con la transición
  original hacia una tarjeta clara. Se conservan juntas la animación y la
  tarjeta actuales para evitar un cambio brusco de color.
- El cambio de color del indicador online quitaba el estado rojo para menos
  de cinco personas. Se mantiene esa información y solo se actualiza el fondo.

La compilación y las comprobaciones de UI/idioma se registran después de la
integración. Un IPA sin firma no demuestra el resultado físico de la nueva
barra flotante ni de la vista Dock.

## Matriz por archivo modificado

Estados: «Ya estaba» es idéntico a main; «Main retenido» conserva una revisión posterior; «Integrado» porta el snapshot; «Combinado» fusiona ambos.

| Archivo | Estado | Motivo |
| --- | --- | --- |
| `EagleCore/Home/EagleHomeToolRoute.swift` | Ya estaba | Contenido idéntico al snapshot en main. |
| `EagleCore/Likes/EagleLikes.swift` | Combinado | Fondo glass nuevo; conserva indicador rojo/verde. |
| `EagleServices/Wallet/EagleWalletThemeCatalog.swift` | Main retenido | Sin arte remoto sin permiso; built-in permanecen. |
| `EagleServices/Wallet/EagleWalletThemeSelection.swift` | Main retenido | Misma lógica de favoritos; se retiene versión posterior. |
| `PartyUI/App/Settings/LinkCreditCell.swift` | Ya estaba | Contenido idéntico al snapshot en main. |
| `config/EagleChineseText.swift` | Combinado | Añade Join the channel; conserva claves previas. |
| `config/EagleRussianText.swift` | Combinado | Añade Join the channel; conserva claves previas. |
| `config/EagleVietnameseText.swift` | Combinado | Añade Join the channel; conserva claves previas. |
| `views/app/settings/CreditsView.swift` | Ya estaba | Contenido idéntico al snapshot en main. |
| `views/app/settings/SettingsView.swift` | Ya estaba | Contenido idéntico al snapshot en main. |
| `views/new/DockCustomizerView.swift` | Main retenido | Preview visual ya presente; se preserva medida correcta de iPad. |
| `views/new/DockGalleryView.swift` | Integrado | Se portó la versión del snapshot. |
| `views/new/EagleAppShellView.swift` | Integrado | Se portó la versión del snapshot. |
| `views/new/EagleBeta10WelcomeView.swift` | Ya estaba | Contenido idéntico al snapshot en main. |
| `views/new/EagleCompatibilityCenterView.swift` | Combinado | Nuevo botón Prepare sobre diagnóstico existente. |
| `views/new/EagleCustomMediaView.swift` | Main retenido | UI actual ya presente; se preservan biblioteca, estado y Apply/Restore. |
| `views/new/EagleDynamicNotification.swift` | Main retenido | La tarjeta conserva el color de la transición Morph existente. |
| `views/new/EagleHomeCards.swift` | Ya estaba | Contenido idéntico al snapshot en main. |
| `views/new/EagleHomeView.swift` | Ya estaba | Contenido idéntico al snapshot en main. |
| `views/new/EagleLikesGuide.swift` | Main retenido | Se conserva explicación rojo/verde y demo de ambos estados. |
| `views/new/EagleNotificationMorph.swift` | Main retenido | Se conserva animación Morph completa. |
| `views/new/EagleRainbowLoadingView.swift` | Integrado | Se portó la versión del snapshot. |
| `views/new/EagleScreenBackdrop.swift` | Ya estaba | Contenido idéntico al snapshot en main. |
| `views/new/GalleryPositionControl.swift` | Integrado | Se portó la versión del snapshot. |
| `views/new/HideDockIslandView.swift` | Main retenido | Preview visual ya presente; se preserva ancho adaptable a iPad. |
| `views/new/HomeLabelColorView.swift` | Ya estaba | Contenido idéntico al snapshot en main. |
| `views/new/IslandGalleryPresentation.swift` | Combinado | Controles glass; conserva selección de filtro y navegación segura. |
| `views/styles/CompleteStyleExperienceView.swift` | Ya estaba | Contenido idéntico al snapshot en main. |
| `views/styles/CompleteStylesView.swift` | Main retenido | Composer, Resonance, spinner y placeholder ya presentes; main añade seguridad. |
| `views/styles/EagleComposerView.swift` | Ya estaba | Contenido idéntico al snapshot en main. |
| `views/styles/EagleResonanceView.swift` | Ya estaba | Contenido idéntico al snapshot en main. |
| `views/styles/EagleStyleHomeComponents.swift` | Main retenido | Se preserva pausa de animación fuera de pestaña/foreground. |
| `views/system/EagleSystemView.swift` | Ya estaba | Contenido idéntico al snapshot en main. |
| `views/tweaks/CardThemeGalleryView.swift` | Main retenido | Galería visual ya presente; miniaturas 480px evitan decodificar 960px por tile. |
| `views/tweaks/CardView.swift` | Main retenido | Preview visual ya presente; main protege importación, Apply y backup. |
| `views/tweaks/passcode/PasscodeExploreView.swift` | Ya estaba | Contenido idéntico al snapshot en main. |
| `views/tweaks/passcode/PasscodeView.swift` | Main retenido | Mock Island y spinner ya presentes; main protege importación/Restore. |
| `views/wallpapers/AnimatedWallpapersView.swift` | Main retenido | Aurora, brillo, mock Island y spinner ya presentes; main añade controles posteriores. |
| `views/wallpapers/WallpaperGalleryView.swift` | Main retenido | Placeholder compacto y spinner ya presentes; main añade controles posteriores. |
| `scripts/verify_dynamic_notifications.sh` | Main retenido | Preview coherente con la tarjeta y Morph conservados. |
| `scripts/verify_eagle_core_project_membership.py` | Main retenido | Gate de proyecto actual prevalece. |
| `scripts/verify_eagle_custom_media_dismissal.py` | Ya estaba | Contenido idéntico al snapshot en main. |
| `scripts/verify_eagle_gallery_position.py` | Integrado | Se portó la versión del snapshot. |
| `scripts/verify_eagle_visual_base.py` | Ya estaba | Contenido idéntico al snapshot en main. |
| `scripts/verify_passcode_gallery_transport.py` | Main retenido | Gate de transporte actualizado prevalece. |
| `scripts/verify_passcode_package_importer.py` | Main retenido | Gate de importación actualizado prevalece. |
| `scripts/verify_passcode_screen_access.py` | Ya estaba | Contenido idéntico al snapshot en main. |
| `scripts/verify_wallet_theme_gallery.py` | Main retenido | Gate Card actual sin arte remoto no autorizado. |

Archivos nuevos del snapshot: `views/new/EagleGlass.swift` se reimplementó con API pública; `views/new/EaglePrepareReportButton.swift` se incluyó; `EagleServices/Wallet/EagleCardThemeStore.swift` no reemplazó el adaptador seguro de main. Los JPG comparativos y los PNG de revisión de Card no se incluyen.
