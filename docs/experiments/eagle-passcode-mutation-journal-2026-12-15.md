# Registro prospectivo de cambios de Passcode en Styles

Rama aislada: `experiment/eagle-passcode-provenance-20261215`. Este cambio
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
el almacén real de originales y el despachador de Restore extraídos de
producción sobre archivos temporales. Simula el escritor de dígitos, Guardian
y la acción posterior de Card. Exige que el segundo Restore marque Passcode
como fallido, conserve Undo y no use una copia directa de procedencia incierta.

## Contrato nuevo

`EagleStylePasscodeMutationJournal` publica `active` antes de los escritores
centrales de Styles: aplicar pack/composición y `restoreSnapshot`, usado por
Undo, Guardian y Restore Original. El rollback de Apply queda cubierto porque
solo se invoca después de publicar `active`. Si la publicación falla, no se
llama al escritor. El registro pequeño se escribe en un temporal con
`O_EXCL`/`O_NOFOLLOW`, se sincronizan archivo y directorio, se renombra y se
relee antes de autorizar efectos. Una entrada malformada o simbólica bloquea
una nueva publicación.

Después de restaurar y leer todos los originales y de confirmar la limpieza
de `OriginalPasscode.plist`, Styles publica `released` con ruta exacta, tamaño
y SHA-256 de cada imagen restaurada. Si esta publicación falla, comunica
Restore incompleto y conserva Undo. Un Restore posterior con el original
ausente solo comunica que Passcode ya está restaurado si **el conjunto
completo de rutas actuales** coincide con el recibo y todos los bytes siguen
iguales. Una variante nueva, un cambio de iOS o un archivo cambiado producen
un fallo explícito; no se usa automáticamente una copia directa histórica.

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
  simbólico; además congela el orden de publicación antes de los escritores.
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

El registro no contiene los bytes originales. Si Guardian reaplica un tema
después de que se eliminó la única copia de Styles, Eagle ahora **detecta**
la pérdida de recuperación y conserva el checkpoint, pero no puede
reconstruir una imagen inexistente. El diseño de generaciones y propiedad
de [Styles Passcode](eagle-passcode-style-ownership-design-2026-12-15.md)
continúa pendiente para resolver esa recuperación sin duplicar hasta 1 GiB
ni llamar «fábrica» a una imagen histórica.

Después de Undo, el registro permanece `active` incluso si los bytes
coinciden con el estado anterior: Undo no confirma la limpieza del respaldo
de Styles ni prueba procedencia de fábrica. El primer Apply directo sin copia
propia se rechaza hasta completar Restore Original o resolver el estado
incierto. Tampoco se puede distinguir una aplicación histórica cuyo registro
y directorio desaparecieron por completo; el gate heredado sigue rojo.
