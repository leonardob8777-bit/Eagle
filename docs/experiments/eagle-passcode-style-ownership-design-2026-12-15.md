# Diseño pendiente: propiedad de Styles sobre dígitos de Passcode

Fecha: 15 de diciembre de 2026. Base examinada: `91aa6cef`. Esta rama de
laboratorio no cambia el target, los respaldos ni la IPA. El gate histórico
`scripts/verify_passcode_style_presence_lab.py --production-gate` seguía
rojo en esa base: una aplicación directa podía guardar el tema de Styles como
«original».

**Estado integrado posterior:** este documento describe el diseño y la base
de laboratorio. Las escrituras nuevas de Styles ya usan el
[registro de mutación](eagle-passcode-mutation-journal-2026-12-15.md), y Apply
directo se bloquea cuando no puede demostrar el original. La puerta estricta
permanece roja para acciones anteriores que perdieron su copia de fábrica.

## Alcance observado en el código

La reserva `EaglePasscodeOperationGate` serializa las acciones dentro de la
app, pero no conserva procedencia tras un cierre. Los siguientes son **todos
los puntos de escritura del motor de Styles** que debe cubrir un recibo:

| Acción | Llamada | Consecuencia para la propiedad |
| --- | --- | --- |
| Aplicar un pack y aplicar un diseño personalizado | Dos llamadas a `CompletePasscodeStyleEngine.apply(images:rollbackFiles:)` | Validan instantánea y targets y luego escriben cada variante. El rollback interno también escribe. |
| Deshacer el último estilo | `restoreSnapshot(snapshot.passcodeFiles)` | Puede devolver un tema anterior; no demuestra que sea el original de fábrica. |
| Restaurar un punto Guardian | `restoreSnapshot(target.passcodeFiles)` | Puede publicar cualquier imagen de un punto verificado; un hash del punto prueba integridad del punto, no procedencia de fábrica. |
| Restaurar originales de Styles | `restoreSnapshot(originals)`, luego `CompletePasscodeOriginalStore.clear()` | Es la única ruta que puede retirar la propiedad si todos los dígitos se leen de vuelta y la limpieza queda comprobada. Un fallo después de `unlinkat` deja el estado incierto. |

`PasscodeView.applyTheme()` recorre `selectedKeys` y llama
`EaglePasscodeThemeManager.applyImage` por ruta. Hoy puede aplicar parte de la
selección antes de fallar otra ruta. El gestor directo crea su backup al inicio
de cada `applyImage`; por tanto, una comprobación solo en la vista llegaría
demasiado tarde para proteger el respaldo si otro consumidor llama al gestor.
`PasscodeView.restoreTheme()` usa `restoreAll`; debe seguir disponible durante
un bloqueo de Apply, pero no puede liberar por sí sola la propiedad de Styles.

## Semántica del recibo propuesto

Un almacén Eagle propio, pequeño y con autoridad explícita, conservaría por
target la ruta absoluta exacta, raíz TelephonyUI y variante, tamaño y SHA-256
de los bytes anteriores a la **primera escritura intentada en la transacción**,
ID de transacción y estado. Una entrada puede enlazar un respaldo directo que
ya era válido antes de Styles, pero no crear ni reetiquetar ese respaldo. El
recibo dice «Styles controla este target desde esta acción»; nunca dice
«imagen de fábrica».

Estados propuestos:

| Estado | Hecho acreditado | Apply directo |
| --- | --- | --- |
| `reserved` | Entrada publicada y sincronizada, sin permiso de llamar al writer todavía. | Bloqueado hasta cancelación comprobada. |
| `attempting` | Se autorizó exactamente una escritura; tras caída, su resultado es desconocido. | Bloqueado. |
| `active` | La escritura tuvo lectura destino positiva. | Bloqueado. |
| `restoring` | Se inició Restore Original; puede haber cambio parcial. | Bloqueado. |
| `restoredVerified` | Todos los targets coinciden con el respaldo de Styles; falta comprobar limpieza. | Bloqueado. |
| `released` | Restore y limpieza fueron comprobados; queda un marcador de cierre, no un archivo ausente ambiguo. | Permitido solo tras nueva comprobación del target. |
| `uncertain` | Falló una publicación, lectura, comparación, rollback o limpieza. | Bloqueado; conservar respaldos. |

Un recibo ausente en una instalación anterior no prueba ausencia de un tema.
La migración de datos antiguos necesita su propia ruta de recuperación y el
gate histórico seguirá rojo hasta cubrirla. El recibo nuevo protege acciones
futuras; no debe convertir `OriginalPasscode.plist` ni un backup directo
histórico en una copia de fábrica.

## Orden y durabilidad necesarios

1. Antes del primer write de **Apply, Undo o Guardian**, validar targets
   exactos, variantes y bytes actuales. Publicar `reserved` para cada target;
   fallar antes de escribir si una ruta no puede verificarse. La publicación
   debe impedir que la pérdida de una entrada parezca «sin recibo»: un índice
   autoritativo con versión/generación, tamaño limitado y fallo cerrado ante
   corrupción. No usar únicamente `UserDefaults` como prueba de publicación.
2. Sincronizar archivo nuevo y directorio de publicación tras el reemplazo
   atómico, comprobar ruta/descriptor con `O_NOFOLLOW`, tipo regular, enlace
   único, tamaño y readback, y volver a comprobar el hash del target justo
   antes de cada writer. Un `Data.write(.atomic)` y readback sin sincronización
   no bastan para prometer supervivencia a pérdida de energía.
3. Publicar `attempting` durable **antes** de invocar `fileAccess.write` o
   `overwriteFile`. Tras éxito y readback publicar `active`. Tras fallo, el
   rollback conserva `uncertain` hasta verificar todos los targets. Una caída
   después de `attempting` no se interpreta como ausencia de cambio aunque
   los bytes actuales parezcan anteriores.
4. En Undo, conservar propiedad hasta un Restore Original explícito. Un Undo
   puede recuperar otro tema y Guardian puede recuperarlo más tarde. Ninguno
   debe liberar por semejanza de bytes con un hash anterior.
5. En Restore Original, mantener el registro `OriginalPasscode.plist` mientras
   se escribe y verifica cada target. Publicar `restoredVerified` antes de
   retirar ese registro. Solo una limpieza comprobada y la publicación durable
   de `released` permiten desbloquear Apply directo. Si el registro desaparece
   pero la limpieza informó error, reabrir el proceso, releer targets y recibo
   y decidir con la prueba persistida; nunca borrar el recibo para forzar
   progreso.
6. `PasscodeView` debe comprobar **toda** la selección antes del primer
   `applyImage`; el gestor directo debe repetir la comprobación antes de
   `backupIfNeeded` y de cada write. Si un target está `reserved`, `active` o
   incierto, rechazar la selección completa con instrucción de usar Restore
   Original de Styles. Restore directo queda permitido, sin cambiar propiedad
   de Styles.

## Motivo para no integrar un parche parcial

Un guard colocado solo en `CompletePasscodeStyleEngine.apply` deja Undo y
Guardian sin cobertura. Una entrada que se borre al completar Undo confunde
«estilo anterior» con «fábrica». Un recibo que se libere justo después del
readback de Restore, antes de confirmar `clear()`, puede permitir un backup
directo sobre un estado incierto. Si el almacén se daña o se pierde, tratar
ausencia como seguro reproduce el defecto. Estas rutas requieren una
transacción de propiedad conjunta y pruebas de caída; no hay un parche de una
sola llamada que mantenga la promesa.

## Pruebas exigidas antes de integrar

- Ejecutar el almacén real en archivos temporales y reabrirlo en otro proceso
  tras cada punto: `reserved`, `attempting`, write, readback, rollback,
  `restoredVerified`, `clear()` antes/después de `unlinkat` y `released`.
- Inyectar escritura parcial/no-op, error de sincronización, falta de espacio,
  archivo/directorio simbólico, sustitución de inode, índice corrupto, ruta
  colisionada y variante nueva. Ningún fallo debe cambiar el original directo
  ni informar un Restore completo sin readback.
- Probar dos Apply de Styles, Undo del último y del primero, Guardian hacia
  tema y hacia estado anterior, Restore Original parcial y completo; comprobar
  que Apply directo es todo-o-nada para selección mixta y que Restore directo
  sigue accesible.
- Mantener el gate histórico rojo hasta disponer de una recuperación segura
  para instalaciones anteriores. Compilación y fixtures no prueban el efecto
  físico; después se necesitan Apply, lectura destino y Restore por modelo y
  versión de iOS.
