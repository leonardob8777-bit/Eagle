# Styles → Passcode directo: procedencia del dígito

Fecha: 15 de diciembre de 2026. Rama aislada:
`experiment/eagle-passcode-styles-provenance-20261215`. No hay cambio de
producción ni IPA en esta rama.

**Estado integrado posterior:** este texto conserva el resultado histórico de
esa rama. La protección de nuevas escrituras de Styles y el bloqueo de Apply
directo sin procedencia verificada están integrados; véase
[el registro de mutación actual](eagle-passcode-mutation-journal-2026-12-15.md).
La puerta estricta sigue roja para acciones antiguas que perdieron el original
antes de existir el registro; esos bytes no se pueden reconstruir con certeza.

## Resultado reproducido

`python3 scripts/verify_passcode_style_presence_lab.py` sigue verde como
caracterización: usa el gestor real de Passcode con archivos temporales y
reproduce que, tras un tema de Styles, Apply directo captura los bytes ya
tematizados como su «original». Restaurar desde Passcode directo vuelve a ese
tema, no a los bytes guardados antes por Styles. El fixture codifica el formato
real de `OriginalPasscode.plist` y el marcador de autoridad de Styles; simula
la escritura final de Styles y no ejecuta un efecto en iPhone.

`python3 scripts/verify_passcode_style_presence_lab.py --production-gate`
exige que el Apply directo **o** conserve un original previamente verificado
**o** se niegue antes de escribir y sin guardar bytes tematizados como
original. En la base de este laboratorio imprimía `RED: direct Apply recorded Styles-themed
bytes as its original` y sale con código 2. Esta puerta deliberadamente no
forma parte de la suite verde hasta que exista una implementación segura.

## Por qué se descartó una solución aparentemente simple

Se prototipó llamar a `EaglePasscodeThemeManager.backupIfNeeded` antes del
primer write de Styles, reutilizando su recibo con ruta exacta y SHA-256.
El prototipo pasó un caso nuevo Styles → directo → Restore con archivos
temporales, pero usaba la ausencia de `OriginalPasscode.plist` para deducir
que el dígito actual era original. Eso **no es demostrable**: una instalación
anterior pudo aplicar Styles antes de que existiera ese registro, perderlo o
restaurarlo de forma incierta mientras la caché conservó el tema. El prototipo
podía convertir el tema en un respaldo etiquetado «original». Se retiró por
completo; no se integra ni se presenta como corrección.

La mera presencia del registro antiguo tampoco basta para decidir el estado:
`clear()` puede fallar antes o después de retirarlo y el usuario puede tener
los bytes ya restaurados. Un registro perdido no demuestra que la caché sea
de fábrica. No se debe reclasificar, sustituir ni borrar esos respaldos.

## Contrato necesario para operaciones futuras

1. Antes de **cada** escritura nueva de Styles, publicar y verificar un
   recibo pequeño que identifique ruta canónica exacta, variante, bytes
   actuales por tamaño y SHA-256, transacción y estado. Publicarlo antes de
   llamar al escritor nativo; si no se puede guardar o leer de vuelta, detener
   Styles sin escribir. El recibo prueba el estado *anterior a esa acción*,
   no una imagen de fábrica.
2. Registrar explícitamente si existe un original directo comprobado **antes**
   de Styles y ligar ese respaldo al recibo por hash. Un backup histórico sin
   tal enlace conserva procedencia incierta. Nunca convertir en original
   directo los bytes actuales solo porque falte el registro de Styles.
3. Passcode directo debe descubrir toda la selección, comprobar todos sus
   targets y recibos antes del primer write, y repetir la comprobación por
   archivo. Si un recibo activo o dañado carece de original comprobado, negar
   Apply con una indicación de recuperación; no hacer una aplicación parcial.
   Mantener intactos los respaldos históricos inciertos.
4. Styles debe marcar el recibo restaurado solo después de verificar todos
   los bytes destino y su limpieza de recuperación. Un fallo parcial, un
   `clear()` incierto, un cambio de ruta o una lectura imposible deja el estado
   activo/incierto. El recibo no se borra para simular éxito.
5. Probar rutas de variante y colisión, índice corrupto, enlaces simbólicos,
   falta de espacio, cierre entre publicación y write, rollback parcial,
   reinicio del proceso y selección mixta. Confirmar en un iPhone real Apply,
   lectura destino y Restore por separado antes de cerrar la puerta.

No existe hoy una prueba fiable de que una caché histórica sin recibo sea de
fábrica. Hasta que exista este contrato, el gate de procedencia queda rojo.

El [diseño de propiedad para operaciones futuras](eagle-passcode-style-ownership-design-2026-12-15.md)
recorre también Undo, Guardian, rollback y la limpieza de Restore. No es una
implementación ni una autorización para reetiquetar respaldos históricos.
