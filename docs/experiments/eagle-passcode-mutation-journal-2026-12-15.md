# Registro prospectivo de cambios de Passcode en Styles

Ramas aisladas: `experiment/eagle-passcode-provenance-20261215` y
`experiment/eagle-passcode-generation-recovery-20261215`. Este cambio
protege operaciones nuevas y evita un falso éxito de Restore; **no acredita
imágenes de fábrica ni recupera historia anterior sin recibos**.

## Problemas reproducidos

1. Styles o Guardian podían cambiar los dígitos antes del primer Apply directo.
   Sin una copia directa previa, ese Apply guardaba el tema como «original».
2. Un Restore Original completo retiraba `OriginalPasscode.plist`. Guardian
   podía reintroducir después un tema de un checkpoint. Un segundo Restore
   Original no encontraba copia, devolvía «omitido» y podía limpiar Undo,
   aunque el tema seguía instalado.
3. Una acción posterior solo de Card podía sustituir LastChange y ocultar el
   rastro inmediato de Passcode. Por ello una comprobación limitada a Undo
   no resolvía el falso éxito.

`characterize_passcode_guardian_after_restore.py --production-gate` ejecuta
el almacén real de originales y los escritores de Restore extraídos de
producción sobre archivos temporales. Simula Guardian, Undo, una modificación
posterior directa y la acción de Card. La ruta nueva exige restaurar de nuevo
los originales verificados después de Guardian y Undo; el estado histórico
`active` sin original continúa detenido y conserva Undo.

## Contrato nuevo

`EagleStylePasscodeMutationJournal` publica `active` antes de los escritores
centrales de Styles: aplicar pack/composición y `restoreSnapshot`, usado por
Undo, Guardian y Restore Original. El rollback de Apply queda cubierto porque
solo se invoca después de publicar `active`. Si la publicación falla, no se
llama al escritor. El registro pequeño se escribe en un temporal con
`O_EXCL`/`O_NOFOLLOW`, se sincronizan archivo y directorio, se renombra y se
relee antes de autorizar efectos. Una entrada malformada o simbólica bloquea
una nueva publicación.

Después de restaurar y leer todos los originales, Styles publica `released`
con ruta exacta, tamaño y SHA-256 de cada imagen restaurada **antes** de
eliminar `OriginalPasscode.plist`. Si la publicación falla, el respaldo
permanece para reintentar. Si la eliminación falla o el proceso termina en
ese intervalo, un Restore posterior valida el respaldo retenido contra el
recibo y puede terminar la restauración y limpieza. También puede hacerlo si
una acción directa posterior cambió los dígitos; no usa el respaldo directo
para este resultado.

Guardian y Undo comparten `restoreSnapshot`. Cuando encuentran `released`,
comprueban el conjunto completo de rutas actuales. Si el respaldo de Styles
permanece, sus rutas, tamaños y hashes deben coincidir con el recibo. Si ya
fue eliminado, solo pueden reconstruirlo mientras **todos** los bytes
actuales coinciden con los hashes de `released`. El respaldo nuevo se relee,
se sincronizan su archivo y el directorio y se confirma la identidad de la
entrada antes de marcar `active` y escribir un dígito. Un fallo en cualquiera
de esos pasos detiene la escritura. Una variante nueva o un respaldo distinto
no se reclasifica como original. La comparación de entradas es por ruta y
hash, independiente del orden del arreglo.

Para un respaldo sin cambios, Styles evita repetir esa sincronización en cada
Apply solo mientras conserva en el proceso la prueba de la misma ruta, inode,
tamaño, tiempos de modificación y cambio, y SHA-256 de los bytes leídos. El
cache se inicia vacío y se invalida al escribir, fallar o limpiar. Por eso
una instalación anterior o un archivo publicado antes de un fallo de `fsync`
deben sincronizarse antes de un nuevo escritor. El rearmado desde `released`
exige sincronización incluso con un respaldo ya conocido.

Un Restore posterior con el original ausente comunica «ya restaurado y
verificado» solo si el conjunto completo de rutas actuales coincide con el
recibo y todos los bytes siguen iguales. Un cambio no explicado produce un
fallo explícito; no se usa automáticamente una copia directa histórica.

El gestor de Passcode directo comprueba el registro antes de crear una copia
nueva. Un registro `active`, malformado o una copia de Styles antigua presente
sin registro impiden adoptar los bytes actuales como «original». Una copia
directa existente y legible conserva su ruta anterior; una copia histórica
sin recibo puede contener ya un tema y no se reclasifica como fábrica.
Con `released`,
solo se admite un primer respaldo para una ruta registrada cuyos bytes
coinciden con el hash guardado. PasscodeView comprueba toda la selección,
sus destinos y tamaños antes de escribir el primer dígito. El gestor repite
la comprobación por archivo. La preparación puede dejar copias **seguras**
de rutas anteriores si falla una publicación posterior; no habrá escrito
imágenes del sistema en esa selección.

## Verificación y límites

- `verify_style_passcode_mutation_journal.py`: publicación, reapertura en
  otro proceso, detección de bytes cambiados, registro corrupto y enlace
  simbólico; además congela el orden de publicación antes de los escritores
  y la publicación de `released` antes de retirar el respaldo.
- `characterize_passcode_guardian_after_restore.py --production-gate`: reintento
  después de una eliminación interrumpida y un cambio directo, Guardian,
  Undo, cambios de hash/layout, respaldo discordante, recibo corrupto,
  entradas reordenadas y el estado histórico ambiguo.
- `verify_style_recovery_reads.py`: inyección de fallo de sincronización del
  respaldo nuevo o retenido, segundo Apply tras el fallo, reintento y mensaje
  «ya restaurado»; el respaldo ordinario sin cambios conserva su ruta rápida.
  Un merge con variante nueva falla antes del escritor si falla `fsync` del
  directorio; el fixture comprueba readback del respaldo previo y el reintento.
- `verify_passcode_style_provenance_guard.py`: bloqueo focal de la primera
  copia ambigua, selección mixta sin escritura, conservación de copias
  directas válidas, `released` verificado y variante nueva.
- `verify_passcode_style_presence_lab.py --production-gate` **permanece rojo
  (exit 2)**: si una versión histórica aplicó Styles y perdió su registro
  antes de esta protección, el tema actual es indistinguible de una imagen
  previa legítima. No se ha reclasificado ese historial.
- Pasaron los verificadores de recuperación, escritura, entrada de Restore,
  coordinación Styles/Passcode, localización y pertenencia de las 310 fuentes
  al target. El typecheck aislado con SDK iPhoneOS 26.5 pasó. La compilación
  completa de la app integrada y la prueba física de estas rutas son gates
  separados.

`fsync` y la lectura posterior se comprobaron en archivos temporales de
macOS. No son garantía absoluta ante pérdida de energía ni prueba de que
`fsync` de directorio funcione en cada iOS admitido. Como esta publicación es
obligatoria, hay que probar en un iPhone la admisión de Apply, Undo, Guardian
y Restore, sus efectos y sus errores antes de entregar un IPA como equivalente
a la versión anterior.

El merge de una variante nueva reemplaza el archivo de respaldo de forma
atómica antes de sincronizarlo. Si falla la sincronización, el writer nuevo
queda bloqueado y Eagle intenta reponer los bytes previos, pero esa reposición
es best effort y no constituye una transacción duradera ante corte eléctrico.
Un nuevo intento vuelve a leer y sincronizar el registro. Cerrar totalmente
esa ventana requeriría un almacén con generaciones y recibos propios, más
prueba física de su publicación y recuperación.

El registro contiene hashes, no las imágenes originales. El rearmado solo
recupera imágenes que todavía están en el sistema y coinciden con el recibo,
o un respaldo de Styles retenido y verificado. Si ambos desaparecieron o
cambiaron, no puede reconstruir una imagen inexistente. El historial anterior
sin recibo permanece ambiguo. [El diseño de propiedad de
Styles](eagle-passcode-style-ownership-design-2026-12-15.md) sigue delimitando
el tratamiento de ese historial; «original» significa imagen previa al
cambio verificado por Eagle, no necesariamente imagen de fábrica.

Después de Undo, el registro permanece `active` incluso si los bytes
coinciden con el estado anterior: Undo no confirma la limpieza del respaldo
de Styles ni prueba procedencia de fábrica. El primer Apply directo sin copia
propia se rechaza hasta completar Restore Original o resolver el estado
incierto. Tampoco se puede distinguir una aplicación histórica cuyo registro
y directorio desaparecieron por completo; el gate heredado sigue rojo.
