# Integración de estabilidad: estado y próximos recibos

Rama: `integration/eagle-stability-2026-12-13`, derivada de
`experiment/eagle-native-clean-teardown` (`b61fbf85`). Las ramas originales
siguen disponibles. Este registro distingue cambios integrados, riesgos
hallados y pruebas que requieren un dispositivo físico.

## Cambios integrados

- El control de ASLR lee los flags de `launchd` con resultado comprobable,
  exige que el offset coincida con la versión de iOS, compara el valor previo
  antes de escribir y exige lectura posterior exacta. Un override distinto,
  incluso dentro del rango habitual, se rechaza antes de acceder a `launchd`.
  Tools indica estado desconocido o error cuando no puede comprobarlo. Véase
  [la revisión ASLR](eagle-aslr-verified-2026-12-13.md).
- La [sonda offline de símbolos de iOS 26](ios26-renderer-diagnostic-2026-12-13.md)
  registra versión, build y hashes de los binarios suministrados, junto con
  métodos de instancia candidatos de Dock y clases de Island. Solo lee archivos
  locales. Los ejecutores de efectos de iOS 26 permanecen cerrados.
- El [firmador PAC](eagle-pac-early-failures-2026-12-13.md) limpia el hilo si
  falla la asignación de su pila y devuelve un fallo reconocible cuando falta
  el gadget o no se puede crear el hilo. Tres consumidores de RemoteCall y la
  ruta de bloque XPC rechazan resultados inválidos antes de usarlos.

## Riesgos nativos abiertos

| Ruta | Hecho observado | Cambio completo necesario antes de integrarlo |
| --- | --- | --- |
| `TaskRop/thread.m:threadsetstate` | Puede dejar `TH_IN_MACH_EXCEPTION` activado si falla `thread_set_state`; en éxito borra un bit que pudo estar activado originalmente. `thread_set_options` no informa si la escritura de 16 bits funcionó. | Guardar el valor original; lectura, comparación, escritura y restauración comprobadas; distinguir éxito, fallo limpio y mutación incierta. Propagar el estado a los dos helpers de RemoteCall y al firmador PAC. |
| `TaskRop/pac.m:remotepac` y sus consumidores | Los fallos tempranos y los consumidores directos quedaron protegidos, pero `signState` todavía puede sustituir un fallo de firma por PC/LR sin firma y continuar. | Auditar la transacción PAC completa, verificar el cierre del hilo auxiliar y hacer fallar `signState` y todos sus llamadores ante un resultado incierto antes de modificar `threadsetstate`. |
| `TaskRop/thread.m:injectguardexc` y `clearguardexc` | Inyección y limpieza de `EXC_GUARD` usan escrituras sin resultado verificable. La limpieza devuelve `void`; sus llamadores pueden seguir con AST pendiente. | Recibos originales por hilo, escrituras comprobadas de 32 y 64 bits, restauración con lectura posterior y cuarentena sin reintento si el resultado es incierto, incluidos los caminos iOS 16. |

Las auditorías aisladas `experiment/eagle-thread-options-restore` y
`experiment/eagle-guard-exception-verification` no modificaron código: un
parche local habría dejado consumidores capaces de continuar tras un fallo.
La expresión `ast &= ~AST_GUARD | 0x80000000` parece extraña, pero su OR no
cambia el resultado porque `~AST_GUARD` ya conserva el bit alto; no se debe
atribuirle un fallo por sí sola.

Los contratos de recuperación pendientes están descritos en
[recibos de `EXC_GUARD`](eagle-guard-exception-receipts-2026-12-13.md) y
[recuperación de `signState`](eagle-pac-signstate-recovery-gate-2026-12-13.md).

## Verificación de la integración

La suite `python3 scripts/verify_release_suite.py` terminó con **320/320**
verificadores aprobados y ocho exclusiones declaradas. Incluye los fixtures
de ASLR y PAC, las rutas de galería, almacenamiento, restauración y pruebas
con simulador. `git diff --check b61fbf85..HEAD` no encontró errores de
formato. La compilación `xcodebuild` Release para iOS, con firma desactivada,
terminó con código de salida cero y produjo un ejecutable Mach-O `arm64e`.

La sonda offline ejecutada sobre el runtime Simulator iOS 26.5 (`23F77`)
generó el mismo JSON que el inventario conservado, incluidos sus hashes.
Esta coincidencia y las pruebas automatizadas no prueban Prepare, Apply,
efecto visible o Restore en un iPhone. Los dos documentos de diseño anteriores
se añadieron después de iniciar la suite y la compilación; no cambiaron el
código que estas verificaron.

## Puertas que siguen pendientes

1. En un iPhone con **la build exacta de iOS 26.0/26.0.1**, registrar Prepare,
   el host real de Dock e Island, geometría y formato de la superficie; después
   probar Apply, lectura posterior, efecto visible y Restore por separado.
   El runtime Simulator 26.5 solo ofrece pistas de símbolos.
2. Para un motor alternativo completo, verificar procedencia y permiso de cada
   archivo y cubrir kernel, VFS, sandbox, RemoteCall, APFS y restauración bajo
   el contrato `EaglePrepareEngine`. Hoy solo está registrado DarkSword; la
   admisión de Prepare no prueba independencia ni efectos.
3. Repetir la aplicación y restauración de las funciones existentes en un
   dispositivo de control iOS 18 y en cada nueva combinación de modelo/build
   antes de abrir puertas generales. Un build `arm64e`, los mocks y un reporte
   de símbolos no acreditan estabilidad física.

No se generó IPA ni se ejecutó Prepare o un efecto en un dispositivo durante
esta integración.
