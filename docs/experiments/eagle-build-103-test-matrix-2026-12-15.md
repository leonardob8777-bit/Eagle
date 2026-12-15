# Eagle 1.0.7 (103): alcance y pruebas de dispositivo

Esta candidata de prueba sale de `integration/eagle-stability-2026-12-13`. Conserva
`origin/main` e `independence/integration` sin cambios. Integra selectivamente
el Swift visual de `feature/eagle-card-gallery`, conservando solo recursos de
origen documentado y las rutas existentes de Apply y Restore. El detalle de
la selección visual está en
[la auditoría de integración](eagle-claude-visual-integration-2026-12-15.md).

## Evidencia local y límites

- La suite completa sobre `416eb980` ejecutó 407 comprobadores: 395 pasaron,
  4 encontraron fixtures anteriores a los cambios visuales, 2 agotaron el
  tiempo por contención del Mac y 6 no llegaron a ejecutar la app porque el
  Simulator temporal se quedó en `bootstatus`. Ocho comprobadores requieren
  entradas manuales o artefactos históricos y quedaron excluidos por el runner.
- Los cuatro fixtures se actualizaron para sus superficies actuales. Las
  pruebas dirigidas posteriores comprobaron Card Gallery con diez temas,
  favoritos y tema activo; serialización Card/Styles; protección de borrado y
  estado de Custom Media en Gallery/Aura/Scenes; 56 resultados de Gallery
  Apply/Restore; y 29 708 casos de consumo de resultados de Aura. La
  compilación genérica iOS y el paquete final se registran por separado.
- Los 12 verificadores que no habían pasado en aquella ejecución se repitieron
  después de reparar cuatro fixtures, aislar los dos timeouts de carga del Mac
  y usar un simulador iOS 26.5 ya iniciado para los seis casos de UIKit. Pasaron
  **12/12**; las ocho exclusiones declaradas del runner siguen aparte. Esta
  repetición complementa la ejecución anterior, no es una nueva ejecución
  completa de 407 verificadores sobre un único commit.
- La rama integrada compiló Release iPhoneOS sin firma tras los cortes de
  Custom Overwrite, Custom Media y reserva nativa. El ejecutable resultante es
  Mach-O `arm64e`, versión 1.0.7 (103). Las comprobaciones del bundle no
  encontraron componente ejecutable Lara ni `libgrabkernel2`; XPF sigue
  presente. Este resultado prueba compilación y empaquetado de la app sin
  firma, no instalación, efecto visible o Restore en hardware. **No se ha
  creado el IPA 103**: quedan puertas de código abiertas y el usuario pidió
  empaquetar solo al terminarlas.
- El reporte previo de un iPhone 16 Pro con iOS 18.6.2 confirma que un IPA
  anterior aplicó y restauró Dock Custom Media y Aura con fluidez. No valida
  automáticamente esta build 103. Un tester comunicó Prepare en iOS 26, pero
  no aportó modelo, build ni hash del IPA. No demuestra Apply o Restore de
  Dock/Island/Aura en iOS 26.
- Eagle no carga un administrador o biblioteca Lara en ejecución; el guard de
  empaquetado revisa todos los Mach-O del bundle. Su motor DarkSword y varios
  servicios nativos aún contienen código de procedencia histórica y llamadas
  directas `ds_*`. Las claves de datos antiguas, el bundle ID y los créditos se
  conservan para que la actualización y Restore sigan siendo posibles. Véase
  [la ruta de independencia](../architecture/eagle-lara-exit-2026-12-15.md).

## Registro mínimo por prueba física

Para cada iPhone: modelo identificador, versión y build exactas de iOS, hash
SHA-256 del IPA instalado y método de firma. Registrar por separado instalación,
apertura, Prepare, efecto visible, lectura/resultado de Eagle, reinicio de
SpringBoard si ocurre y Restore. Un botón que muestre una vista previa dentro
de Eagle no prueba que el dispositivo haya cambiado.

| Escenario | Acción y resultado que se debe registrar |
| --- | --- |
| Actualización | Instalar sobre la versión actual; comprobar que bibliotecas, favoritos, fondos, temas, Passcode y respaldos anteriores siguen disponibles. |
| Prepare | Ejecutar una sola vez donde la matriz de Eagle lo admita; guardar el reporte de preparación y anotar si la sesión queda lista o en cuarentena. |
| Island y Dock existentes | Aplicar un tema estático y uno animado disponible; comprobar el efecto real, luego Restore y su aspecto original. |
| Custom Media | Importar foto y video, ajustar y previsualizar, aplicar en Island y Dock por separado, observar el efecto real y restaurar. Comprobar que Delete protege el archivo aplicado o incierto y que un reemplazo verificado libera el archivo anterior. |
| Aura y Scenes | Aplicar y restaurar cada superficie usada; alternar con Custom Media y comprobar que las otras superficies conservan su estado y fuentes. |
| Card, Styles y Passcode | Aplicar un tema Card, probar favoritos/tema activo y Original; cruzar con Styles y verificar que una operación Card concurrente pide reintento sin perder el respaldo. Aplicar un diseño Passcode y restablecer el original. |
| Interfaz | Abrir galerías, Ajustes y selector de idioma en modos claro/oscuro; comprobar barra, textos, navegación y ausencia de bloqueo al volver a la app. |

En iOS 26.0/26.0.1 se registra Prepare por separado. El renderer actual de
Dock/Island/Aura está bloqueado por versión hasta identificar en dispositivo
el host visual, el formato, el resultado, la lectura posterior y Restore por
superficie. No se deben forzar llamadas remotas para saltar esa puerta. Para
iOS 26.1 y posteriores, la
[corrección de CVE-2025-43520 publicada por Apple](https://support.apple.com/en-kz/125632)
limita esa ruta de kernel; otras funciones de Eagle tienen puertas propias y
se evalúan por separado.

Un resultado negativo debe incluir el primer paso que falló y su reporte,
sin repetir Prepare o Apply a ciegas en la misma sesión. Una restauración
fallida o incierta conserva los recursos de recuperación hasta que el estado
pueda verificarse.
