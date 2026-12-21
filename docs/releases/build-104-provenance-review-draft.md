# Build 104: revisión de procedencia (borrador)

Esta revisión compara `v1.0.7` (build pública 102) con la rama candidata
`feature/eagle-access-expansion-20261220` en `90cbf0de`. Es una revisión de
fuentes y recursos locales, no una aprobación jurídica ni una publicación.

## Evidencia localizada

- Eagle conserva su licencia AGPL-3.0 y atribución a Lara en `LICENSE` y
  `README.md`. La copia `EagleSources/licenses/LICENSE_Eagle_AGPL3.txt` es
  idéntica byte a byte al texto raíz para acompañar el binario distribuido.
- Los adaptadores de [hotd0g](../../EagleSources/licenses/NOTICE_hotd0g.md)
  y [worse_query](../../EagleSources/licenses/NOTICE_worse_query.md) indican
  proyecto, autores, revisiones y alcance de la adaptación. Sus textos GPLv3
  están en `EagleSources/licenses/`; los encabezados nativos conservan la
  atribución. El puente de [Kamui](../../EagleSources/licenses/NOTICE_Kamui.md)
  conserva el aviso MIT. El código de estas rutas se publica con el repositorio
  Eagle; los tres avisos cubren las adaptaciones identificadas aquí.
- La galería Card genera sus diez fondos mediante formas y colores en
  `EagleWalletThemeCatalog.swift`; no descarga ni incorpora imágenes de
  terceros. El catálogo de fuentes fija revisiones, sumas SHA-256 y licencias
  de Fira/Go, y no agrega fuentes binarias al paquete.
- En el diff desde la build 102 no hay archivos binarios nuevos de arte en
  `EagleSources/`. El PNG nuevo bajo `design-assets/` y el GIF bajo
  `scripts/fixtures/` no son recursos de la app. Los archivos de medios que
  aparecen como renombrados conservan su contenido de la release anterior.
- Los avisos y licencias de terceros de `EagleSources/licenses/` ya aparecen
  en la compilación local anterior de Eagle.app. La nueva copia AGPL solo puede
  comprobarse en una compilación hecha después de integrar este cambio.

## Comprobación antes de empaquetar

`python3 scripts/verify_eagle_license_bundle.py --app RUTA/Eagle.app` debe
confirmar la identidad de actualización `com.leonardobaptiste.laracustom` y
la igualdad exacta de todos los avisos y licencias del directorio de fuentes.
Sin `--app`, el verificador compara la copia AGPL con `LICENSE` en la fuente.

Antes de ofrecer la build 104, fijar el commit final en las notas de release,
publicar su fuente correspondiente junto con el IPA exacto y conservar los
avisos empaquetados. Cualquier nuevo recurso visual remoto que se añada al
catálogo requiere revisar sus permisos y créditos por separado; el catálogo
procedimental actual no autoriza por sí mismo obras futuras de terceros.
