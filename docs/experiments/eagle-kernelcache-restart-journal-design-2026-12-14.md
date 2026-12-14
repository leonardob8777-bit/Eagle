# Recuperación de kernelcache después de cerrar Eagle

## Hallazgo comprobado en el código

La captura automática puede dejar `kernelcache.eagle-previous` y el archivo
activo después de que `dlkcache()`/XPF haya guardado offsets, pero antes de que
`finishCapture()` compruebe por última vez ambos nombres y comunique el
resultado. Un cierre en esa ventana pierde el recibo de inode, que hoy solo
vive en memoria. Al volver a abrir Eagle, `EagleApp.swift` llama en este orden
a `init_offsets()`, `offsets_init()` y
`emergencyfixfunctiontobereplacedlateronquestionmark()` dentro de la reserva
de kernelcache. `init_offsets()` ya puede abrir el archivo activo mediante XPF
si encuentra preferencias del mismo dispositivo y build; por eso comprobar el
backup únicamente alrededor de `emergencyfix...` llega tarde.

Una copia `.eagle-previous` no demuestra por sí sola un error: también puede
quedar después de una validación correcta si falla su eliminación. Bloquear
todo arranque con backup dejaría sin offsets a ese usuario y la acción actual
«Quitar kernelcache» protege la copia en vez de eliminarla. No se cambió el
arranque en esta rama experimental.

## Protocolo propuesto

Crear un diario versionado y acotado junto al kernelcache, separado de las
preferencias de offsets. El diario necesita un identificador de operación,
modelo y build del sistema, fase (`pending` o `validated`) y, cuando existan,
identidades `dev+ino` del activo y del backup. La fase validada debe ligar el
archivo que XPF leyó a la misma imagen cuya publicación se comprobó; además
hay que contrastar la identidad de la imagen del kernel con la build actual.
XPF abre hoy un pathname, por lo que las comprobaciones de inode antes y
después no prueban por sí solas qué objeto abrió entre ambas. Hay que verificar
si XPF admite un descriptor o una instantánea con identidad estable antes de
atribuirle esa garantía al diario. La identidad de runtime guardada en
preferencias identifica el dispositivo y la build de iOS, pero no prueba que
el archivo importado sea la imagen correspondiente. Una prueba de `dev+ino`
tampoco protege frente a una escritura *in place* del mismo inode; el diseño
final debe decidir si añade
metadatos o un digest sin imponer una lectura de 1 GiB en cada arranque.

### Caracterización del hueco de pathname

`python3 scripts/characterize_xpf_path_substitution.py` extrajo y compiló la
función real `kernelcachefilepreflight` de `offsets.m` en macOS. También
comprobó que `resolvekernoffsets` llama al preflight antes de XPF, que
`init_offsets` también abre XPF, y que la entrada del `libxpf.dylib` arm64e
incluido llama a `open(path, O_RDONLY)`, `fstat` y `mmap`. En el fixture, un
archivo IMG4 A pasó el preflight y un `open` sin sustitución leyó A. Después de
renombrar A y poner B en el mismo pathname, el segundo `open` leyó B. El
fixture repuso A antes del último `lstat`: las comprobaciones de inode anterior
y posterior vieron A aunque la apertura intermedia leyó B. Repitió el caso
poniendo un symlink hacia otro archivo después del preflight; ese `open`
siguió el enlace. Ambas inyecciones pasaron el 14 de diciembre de 2026.
El fixture modela únicamente la apertura inicial del binario incluido: no
ejecuta el XPF de iOS, no analiza un kernel real y no prueba el resultado en
un iPhone. Sí demuestra por qué un diario basado solo en el inode comprobado
antes y después no puede atribuir con certeza los offsets a la imagen leída
en el intervalo.

1. Adquirir `EagleKernelCacheOperation` y comprobar el estado anterior.
   Antes de aparcar o publicar, persistir `pending`. Una captura nueva no debe
   sobrescribir un diario pendiente ni atribuirse un backup anterior.
2. Escribir el diario en un staging creado con `O_EXCL|O_NOFOLLOW`, formato y
   tamaño limitados, validar su descriptor, sincronizar contenido y renombrar
   de forma atómica. Sincronizar el directorio antes de iniciar la mutación.
   Si alguna garantía de sincronización no está disponible en el dispositivo,
   detener la captura y conservar el estado anterior. La transición entre
   `pending` y `validated` necesita el mismo cuidado; `UserDefaults` por sí
   solo no constituye un recibo durable de este orden.
3. Después de publicar, cerrar el descriptor redirigido y ejecutar XPF.
   Volver a comprobar el activo y el backup. Solo entonces persistir
   `validated` con las identidades observadas. Si el backup no puede borrarse,
   conservar este recibo para que un arranque posterior reconozca la captura
   validada. Si cambia cualquiera de los nombres, conservar `pending` y
   comunicar recuperación necesaria.
4. Al eliminar correctamente el backup, retirar el diario mediante limpieza
   selectiva. Un error al retirar un diario validado no debe borrar el activo;
   el siguiente arranque puede comprobar y limpiar el recibo sobrante.
5. La importación manual debe participar en el mismo protocolo. Se conserva
   la ruta existente para importar un archivo cuando no hay activo y sí hay
   backup; la importación no puede borrar ese respaldo por pathname ni
   convertir un recibo pendiente en validado antes de XPF y la lectura
   posterior. Una importación satisfactoria con backup retenido necesita su
   propio recibo validado.

En el arranque, evaluar el diario **antes** de llamar a `init_offsets()`.
Separar la inicialización de offsets estructurales de la apertura opcional de
XPF: incluso con un diario pendiente, los valores estructurales necesarios
para Prepare deben inicializarse. Solo un estado sin backup ni diario pendiente,
o un recibo validado que coincida con activo, backup, modelo y build, puede
entrar en XPF y en `emergencyfix...`. Un recibo ausente, incompleto, ilegible o
incoherente se trata como estado de recuperación y se comunica en la interfaz;
no debe convertirse en `hasOffsets=true` por preferencias antiguas. Para
instalaciones anteriores sin diario, un backup existente se considera
desconocido, no validado por inferencia.

## Recuperación visible

Ofrecer primero exportación de la copia para que el usuario pueda conservarla
sin modificar el activo. La exportación debe verificar identidad antes y
después de copiar. Una restauración selectiva solo debe estar disponible si
el recibo liga el backup a esta operación y al dispositivo/build y si la
publicación restaurada admite lectura posterior. Si no hay recibo verificable,
mostrar diagnóstico y mantener ambos archivos para asistencia; no presentar
«Quitar kernelcache» como reparación de una recuperación incierta. Una opción
explícita de descartar el backup, si se añade, debe comprobar su identidad y
separarse de la limpieza ordinaria. No usar un borrado global de Documentos.

## Fixtures necesarios antes de integrar

| Corte inyectado | Resultado al reabrir |
| --- | --- |
| Antes y después de persistir `pending`, antes de aparcar | Sin XPF sobre un archivo incierto; estado anterior intacto o recuperación visible. |
| Después de aparcar y antes de publicar | Backup intacto, offsets guardados ignorados, recuperación visible. |
| Después de publicar y antes de XPF | Activo y backup conservados; ninguna preferencia antigua habilita XPF. |
| Después de que XPF guarde offsets y antes del último readback | `pending` bloquea `init_offsets` y `emergencyfix`; no hay falso `hasOffsets`. |
| Después de persistir `validated`, antes de limpiar backup | Solo la pareja exacta de inodes y build permite reutilización. |
| Después de borrar backup, antes de retirar diario | Activo validado sigue utilizable; diario sobrante se limpia selectivamente. |
| Archivo activo, backup o diario sustituido, truncado, enlazado o ilegible | No se borra el nuevo ocupante ni se inicia XPF con su nombre. |
| Importación con backup varado y fallo de validación o cierre | El backup sigue recuperable; no se informa restauración sin recibo. |

Los fixtures deben ejecutar el helper real sobre archivos temporales, incluir
un test del orden de arranque que intercepte las dos entradas XPF y comprobar
que la inicialización estructural sigue ocurriendo. Se requieren compilaciones
`arm64e` públicas y de laboratorio, además de prueba física por modelo/build
antes de afirmar que la reversión de vnode o los offsets obtenidos son seguros.
Este diario no resuelve la carrera entre `lstat` y `unlink`, las referencias de
vnode ni la restauración de `v_data`.
