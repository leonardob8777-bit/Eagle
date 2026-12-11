# Integración visual sobre Eagle General Stability

Fecha: 11 de diciembre de 2026. Rama de integración: `integration/eagle-general-visual`.

## Procedencia y alcance

- Base: `stability/eagle-general` (`4da9b703`). El trabajo visual sin commit procede de `feature/eagle-card-gallery` (`3fd52853` más su árbol local). Ambas ramas originales se conservaron.
- Se integraron las vistas, textos, localizaciones y comprobaciones visuales. `CardView.swift` se fusionó a mano para conservar el importador de Fotos/Archivos, la admisión por solicitud, el límite de 16 MiB, el respaldo original, la lectura posterior a la escritura y la restauración de la base estable.
- El botón **All** de Island se retira; Static, Live y Saves permanecen. El cambio de idioma difiere la reconstrucción de pestañas mientras hay un modal abierto.
- La galería de medios propios conserva la selección y reutilización de recursos importados, además de la nueva vista previa y el botón Apply.
- Los diez temas Card integrados originalmente siguen disponibles sin red. La galería Card visual añade carrusel, filtros, favoritos, vista previa y elección de tarjeta sin crear otra ruta de escritura a Wallet.

## Recursos externos

El trabajo visual de Card incluye un catálogo remoto experimental cuyos dos artes documentados se obtuvieron de Pinterest sin permiso de uso acreditado. La integración deja desactivada su carga y aplicación. Los archivos de revisión y comparación permanecen solo en la rama de origen; no se incorporan como recursos de la app. Un catálogo remoto futuro requerirá procedencia y licencia comprobadas, límites de descarga y caché y pruebas de lectura, aplicación y restauración.

## Límites de esta validación

La compilación y las comprobaciones locales acreditan integración de código, no un efecto físico. No se generó IPA. La aplicación de Island, Dock y Card en iOS 26 requiere pruebas con build y dispositivo exactos, lectura del resultado, restauración y registro de fallos. Los gates nativos de versión y dispositivo no se amplían por estos cambios visuales.

## Comprobaciones locales

- Compilaciones `Debug` y `Release` para iPhone `arm64e`, sin firma: correctas. No se empaquetó IPA.
- Suite `verify_release_suite.py`: 267/279 aprobadas. Los 12 verificadores fallidos se ejecutaron también en `stability/eagle-general` y fallaron allí por las mismas causas: `verify_eagle_bundled_overlay`, `verify_eagle_dock_lifecycle`, `verify_eagle_log_files`, `verify_eagle_status_bar`, `verify_eagle_utility_preferences`, `verify_file_editor`, `verify_file_preview_resources`, `verify_font_targets`, `verify_sandbox_token_adapter`, `verify_style_recovery_models`, `verify_style_recovery_reads` y `verify_tools_access`. No se cambiaron archivos nativos para adaptar esas pruebas de paridad antiguas.
- La ruta de Card se comprobó con los verificadores de catálogo/selección, seguridad, respaldo, acceso a archivos, descubrimiento y observación. La selección Live de Island con catálogo tardío, los favoritos Dock/Island, el cierre de Custom Media y la cobertura vietnamita también pasaron sus pruebas específicas.
- No hubo prueba física de esta rama. La confirmación anterior del usuario de foto aplicada y restaurada en Dock con iOS 18.6.2 corresponde a otra compilación y no demuestra el resultado de esta integración.
