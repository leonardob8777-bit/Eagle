# Passcode: copia original perdida tras una aplicación directa

**Estado integrado posterior:** la marca de esta prueba protege la pérdida
de una copia directa, y el
[registro de mutación de Styles](eagle-passcode-mutation-journal-2026-12-15.md)
bloquea nuevas aplicaciones cruzadas sin original comprobado. Los párrafos
inferiores describen el estado de la primera rama de laboratorio; una acción
antigua sin recibo y sin copia de fábrica sigue sin poder restaurarse con
certeza.

## Fallo reproducido

Con `EaglePasscodeThemeManager` real, el primer Apply guarda los bytes de
fábrica y aplica un tema. Si después desaparece la copia de `Originals`, el
siguiente Apply vuelve a copiar el dígito actual, ya tematizado, como si fuese
el original. Restore termina entonces en el tema anterior. El laboratorio
macOS reprodujo esa secuencia antes del cambio; no se observó en un iPhone.

## Candidato aislado

Antes de cada primera escritura, el gestor guarda en `UserDefaults` la ruta
exacta del dígito que ya intentó cambiar. La marca permanece tras Apply y
Restore. Si la copia de esa ruta desaparece, otro Apply falla antes de tocar
el sistema: no vuelve a adoptar el tema como original. Un Restore completo
rechaza también una ruta marcada sin copia antes de restaurar cualquier otro
dígito. La creación de una copia nueva exige lectura posterior idéntica antes
de marcar la ruta. Los respaldos heredados siguen siendo legibles, y el
primer Apply conserva el comportamiento existente.

`verify_passcode_write_safety.py` ejercita Apply, pérdida de copia, nueva
instancia del gestor, rechazo previo a escritura, Restore incompleto y
recuperación de la copia exacta. También comprueba lectura de un respaldo
heredado y bloqueo de un nuevo Apply si luego desaparece. Pasaron además
`verify_passcode_recovery.py`, los verificadores de ruta, acceso, entrada de
Restore, coordinación entre flujos e idioma. La prueba de recuperación reparó
explícitamente una copia que su propio caso de corrupción había retirado;
el nuevo guard no permite tratarla como inexistente durante un Restore final.

## Límites

La marca no demuestra el contenido de una copia alterada que siga siendo
legible. `UserDefaults` no es una transacción durable con la escritura del
sistema: la pérdida simultánea de marca y copia aún se parece a un primer
uso. Las aplicaciones hechas antes de esta versión no tienen marca. El
original guardado por `CompletePasscodeOriginalStore` al aplicar Styles
todavía no se comparte con el gestor directo; Styles primero y luego Apply
directo puede adoptar bytes tematizados si no existe copia directa. Esta
ruta necesita un puente de originales verificados antes de declarar seguro
el flujo combinado. No hubo prueba física ni build de app en esta rama.
