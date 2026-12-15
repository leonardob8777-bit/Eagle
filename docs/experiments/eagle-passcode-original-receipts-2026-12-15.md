# Passcode: integridad y recuperación de originales nuevos

## Fallos reproducidos en `b90f78f3`

El fixture compiló el `EaglePasscodeThemeManager` real con archivos temporales
y acceso a archivos simulado. Tras Apply, Restore verificado y pérdida de la
copia, una nueva aplicación fallaba aunque el dígito actual seguía siendo el
original: `BASELINE_REAPPLY_BLOCKED_AFTER_VERIFIED_RESTORE=true`. Una copia
original modificada con el mismo tamaño se leía como válida:
`BASELINE_ACCEPTS_SAME_SIZE_ALTERATION=true`. No se observó ninguno de los
dos fallos en un iPhone.

## Candidato aislado

Solo al capturar una copia nueva, antes de cualquier escritura del dígito,
Eagle publica un recibo de hasta 1024 bytes en
`Application Support/EaglePasscode/OriginalReceipts`. Incluye la ruta exacta
del dígito, su tamaño y el SHA256 de sus bytes. Se comprueba el recibo tras
escribirlo, se guarda una marca de que será obligatorio y después se publica
y relee la copia original. La marca se conserva tras Apply y Restore.

La lectura de copias nuevas exige tamaño y hash idénticos. Una copia corrupta
o un recibo perdido/corrupto bloquean Apply y Restore antes de escribir el
dígito. Si desaparece la copia y el recibo sigue válido, Eagle solo la
reconstruye cuando el dígito actual coincide exactamente con los bytes
registrados. Esto permite repetir Apply o Restore después de una restauración
verificada, sin convertir un tema todavía aplicado en un supuesto original.

La revisión cruzada detectó otro flujo: las dos entradas de Styles hacían
`originalDataIfAvailable(...) ?? file.data`. Con un recibo inválido,
`originalDataIfAvailable` devolvía `nil` y Styles podía guardar el dígito
actual, ya tematizado, como supuesto original. Un fixture con el gestor real
del commit anterior reprodujo
`OLD_STYLES_SAVES_THEME_AS_ORIGINAL=true`. Ahora ambas entradas llaman a
`originalDataForStyleSnapshot` y exigen un resultado antes de guardar
`CompletePasscodeOriginalStore`, iniciar Undo o aplicar efectos. El gestor
devuelve la copia verificada; si hay recibo válido y la copia desapareció,
solo la reconstruye desde bytes que coincidan con su hash. Un recibo inválido,
una copia presente pero ilegible o marcas protectoras malformadas bloquean la
captura. Con una copia ausente sin recibo ni marca, Styles conserva su
comportamiento de primer uso y captura los bytes actuales; eso no constituye
una prueba de fábrica.

El nombre del recibo deriva del nombre de la copia heredada. Dos rutas que
colisionen bajo el mapeo histórico de barras a guiones bajos comparten así
ranura de recibo; la comprobación de ruta exacta rechaza la segunda. Las
copias Lara y las copias Eagle anteriores sin recibo conservan su lectura y
restauración previas. Una ruta ya aplicada que pierde una copia antigua sigue
bloqueada: no se deduce el original de los bytes actuales.

## Verificación y límites

`verify_passcode_write_safety.py` pasó con escritura parcial, rollback,
pérdida de copia antes y después de Restore, relanzamiento, alteración del
mismo tamaño, recibo perdido/corrupto, directorio de recibos redirigido,
colisión de nombre y copias heredadas. El fixture compila además los dos
bloques reales de Styles: rechaza el tema actual con copia/recibo inválido,
conserva un original Lara legible y admite el primer uso sin historial.
`verify_passcode_recovery.py` pasó
con los diez dígitos, rollback y preflight de restauración. También pasaron
los verificadores de ubicación de copias, entrada de Restore y coordinación
con Styles. No se compiló la app ni se generó IPA en esta rama.

El recibo protege la integridad de copias *nuevas* frente a corrupción
accidental; no autentica a un proceso capaz de editar a la vez copia,
recibo y preferencias. `UserDefaults` no es una transacción durable con la
escritura del sistema: la pérdida simultánea del recibo y su marca deja el
caso indistinguible de una copia anterior sin recibo. Las copias heredadas no
ganan un hash retroactivo. La captura inicial aún representa los bytes
presentes antes del primer Apply directo; no prueba que sean de fábrica si
Styles o una versión histórica los cambió antes. No se creó un puente con
`CompletePasscodeOriginalStore` porque esos antecedentes no proporcionan
procedencia suficiente para declarar un original de fábrica. La
publicación atómica fue probada ante fallos de proceso, no ante pérdida de
energía ni en el contenedor real de iOS.

## Aclaración de Restore directo

La vista Passcode ahora describe su acción como restaurar las imágenes
guardadas y avisa que, si Styles ya estaba activo cuando se hicieron las
copias directas, puede reaparecer ese tema. Solo cambian el texto de la vista
y sus traducciones; `restoreAll`, sus lecturas y escrituras permanecen iguales.
La aclaración no convierte una copia histórica en un original de fábrica.
