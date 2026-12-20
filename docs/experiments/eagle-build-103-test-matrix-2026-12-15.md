# Eagle 1.0.7 (103): alcance y pruebas de dispositivo

> Registro histórico de la candidata 103. La rama de integración abrió
> después intentos nuevos de Prepare y del renderer iOS 26; consulte la
> [matriz comunitaria actual](../compatibility-community-candidates-2026-12-20.md).

Esta candidata de prueba sale de `integration/eagle-stability-2026-12-13`. Conserva
`origin/main` e `independence/integration` sin cambios. Integra selectivamente
el Swift visual de `feature/eagle-card-gallery`, conservando solo recursos de
origen documentado y las rutas existentes de Apply y Restore. El detalle de
la selección visual está en
[la auditoría de integración](eagle-claude-visual-integration-2026-12-15.md).

## Evidencia local y límites

- La ejecución completa sobre `f3dd0330` terminó **425/425**, con ocho
  verificadores excluidos por requerir un IPA, artefactos o entradas manuales.
  Incluye compilación aislada Debug y Release del núcleo, almacenamiento y
  recuperación, Passcode, Card, medios personalizados, Aura, Scenes, Dock,
  Island y pruebas UIKit en un simulador iOS 26.5. El resultado reproducible
  está en `build/release-103-f3dd0330.log` y
  `build/release-95-checks/results.json`. El simulador comprueba la interfaz y
  lógica local; no prueba efectos de sistema en iOS 26.
- La app compiló Release iPhoneOS sin firma en `f3dd0330`, sin errores ni
  avisos en `build/main-f3dd0330-release.log`. El ejecutable es Mach-O
  `arm64e`, versión 1.0.7 (103); el guard del bundle no encontró componentes
  ejecutables Lara. Esto prueba compilación y contenido de la app, no su
  instalación, efecto visible o Restore en hardware.
- Una Escena mixta solo aplica Dock/iconos si su Style creó y confirmó un Undo
  ligado al token de esa Escena. Si falta un pack o falla Undo, registra el
  bloqueo y deja esas partes sin cambiar. Guardian tampoco inicia Restore
  mientras la Escena reserva Styles. Las pruebas host y la revisión de fuente
  pasaron; el cruce físico sigue sin probarse.
- Las puertas estrictas se ejecutaron aparte: vida de helpers PAC y
  recuperación Guardian/Undo de Passcode pasaron. `signState` sigue rojo por
  respuestas PC/LR crudas y dos excepciones pendientes; EXC_GUARD sigue rojo
  por limpiezas sin lectura comprobable; Passcode histórico sigue rojo si una
  acción anterior perdió sus bytes de fábrica antes del registro actual. No
  se trataron estos resultados como fallos de la suite ordinaria ni se
  desactivaron las puertas.
- **No se ha creado el IPA 103.** Quedan esas puertas nativas y la prueba
  física de esta build; el usuario pidió empaquetar al finalizar el trabajo,
  no antes.
- El reporte previo de un iPhone 16 Pro con iOS 18.6.2 confirma que un IPA
  anterior aplicó y restauró Dock Custom Media y Aura con fluidez. No valida
  automáticamente esta build 103. De otro tester se recuerda la activación de
  Hide Island en una combinación que la versión pública marcaba como no
  compatible; el usuario aclaró que no conoce con certeza modelo, versión de
  iOS ni efecto de Apply o Restore. Su IPA aportado es una build 1.0.7 (102), SHA-256
  `61ceb96055e4276bf60ec524cca51848cda1db282e339a16b14223d80a71c13d`,
  distinta de la build 102 de integración y de esta candidata 103. El
  [registro del tester](eagle-device-feedback-ios26-prepare-20261215.md)
  conserva la secuencia de aclaraciones sin atribuirla a iOS 26 ni a los
  efectos de esta rama.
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
