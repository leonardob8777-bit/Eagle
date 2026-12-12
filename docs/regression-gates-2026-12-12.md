# Reparación de verificadores heredados

Fecha: 12 de diciembre de 2026. Base: `integration/eagle-general-visual` (`c0a0b40b`).

La suite anterior aprobó 267 de 279 verificadores. Los 12 fallidos se reprodujeron también en `stability/eagle-general`; no eran una regresión de la integración visual. Esta reparación cambia solo `scripts/`, no el código de la app, las puertas nativas ni el IPA de prueba ya entregado.

| Causa comprobada | Verificadores | Reparación |
| --- | --- | --- |
| La compilación aislada omitía fuentes actuales o apuntaba al antiguo árbol `lara/`. | `verify_eagle_dock_lifecycle`, `verify_file_preview_resources`, `verify_sandbox_token_adapter` | Incluir las fuentes de identidad/VFS y usar `app_source_path`; mantener los fixtures inertes. |
| Una referencia de archivo completo era anterior a cambios revisados de seguridad, preferencias o presentación. | `verify_eagle_bundled_overlay`, `verify_eagle_log_files`, `verify_eagle_status_bar`, `verify_eagle_utility_preferences`, `verify_font_targets`, `verify_tools_access` | Conservar los cortes históricos y pruebas funcionales; comparar los archivos actuales con su último commit revisado y comprobar los invariantes de cada operación. |
| La presentación de Styles cambió, pero las comparaciones de recuperación exigían identidad de toda la vista antigua. | `verify_style_recovery_reads`, `verify_style_recovery_models` | Comparar clases y métodos de recuperación con sus transformaciones históricas; ejecutar los casos de lectura, error y restauración. |
| El editor ahora vuelve a leer el archivo tras guardar correctamente. | `verify_file_editor` | Simular la conclusión de esa lectura en el fixture y exigir una sola solicitud de recarga tras éxito. |

Los 12 verificadores reparados pasaron individualmente. Sus pruebas de mutación, compilación aislada y casos de archivo temporal siguen activas. Este resultado no equivale a instalar la app ni a validar efectos físicos de Island, Dock o Card; la prueba de dispositivo sigue siendo una puerta distinta.

La suite completa `scripts/verify_release_suite.py` terminó después de las reparaciones con **279/279 aprobadas**. El propio runner mantiene 8 exclusiones declaradas para artefactos históricos, helpers y pruebas con simulador o entradas explícitas. El IPA `Eagle-visual-integrado-c0a0b40b-1.0.7-102.ipa` conserva su hash SHA-256 `fd6f4e0fda467dc5c8f80071f28a71b9cedb0ac7a9d77315080a77091dfabf4a`; estas reparaciones no cambian el binario.
