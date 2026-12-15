# Candidato de dueño único del log: ciclo real proyectado

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-logger-single-owner-product-2026-12-14`, desde
`1f37f3f1`. Este cambio añade solo un laboratorio en `scripts/fixtures/` y
`scripts/lab_diagnostic_single_sink_candidate.py`. No modifica `EagleSources`,
Prepare, la matriz de compatibilidad ni el IPA.

## Problema que sigue en producción

`lab_diagnostic_full_cycle.py` compila el logger Swift productivo y los
escritores extraídos de `darksword.m` y `utils.m`: una línea DarkSword con
callback se escribe dos veces, una por el escritor nativo y otra por
`globallogger.log(batch)`. Si el nombre `eagle.log` cambia antes de la primera
apertura nativa, ambos escritores controlan inodes distintos. Pasar el
callback a solo presentación quita el duplicado, pero no corrige el split.

## Contrato del candidato

El C de laboratorio recibe un descriptor abierto de forma segura por
`EagleDiagnosticLogger`, lo duplica con `F_DUPFD_CLOEXEC` y lo fija por
dispositivo e inode. Un mutex serializa escritura, `fsync`, truncado y
recuperación. Swift y las funciones **reales extraídas** de `pe_log` y
`utils_log_file` llaman al mismo sink en la proyección. El callback DarkSword
actualiza la lista visible sin volver a escribir la línea. El descriptor del
sink permanece abierto durante `stopcapture()`, de modo que un mensaje nativo
sin host aún entra al archivo. Reinstalar un inode distinto se rechaza.

Si la apertura inicial falla, el sink acepta como **pendientes en memoria**
hasta 64 KiB. `append` devuelve `1`, que no significa escritura persistida.
Una apertura segura posterior descarga los bytes una vez y sincroniza el
archivo. `clear` antes de recuperar descarta esa cola y deja el estado
pendiente. Si se supera el límite o una escritura falla, incluso tras un byte
parcial o por `ENOSPC` simulado, el sink entra en cuarentena y rechaza
nuevas mutaciones. La proyección del logger expone
`filePersistenceNotice` como estado observable: pendiente o fallo; el borrado
fallido conserva los mensajes visibles. El estado activo solo indica que hay
archivo abierto, no garantiza durabilidad frente a una caída o apagado.

## Evidencia reproducible

`python3 scripts/lab_diagnostic_single_sink_candidate.py` compila la fuente
Swift productiva con transformaciones controladas, las funciones nativas
extraídas y el sink C. Pasaron en procesos descartables:

| Caso | Comprobación |
| --- | --- |
| Ciclo normal | Rotación, callback UI, stdout, `clear`, stop/reopen, nativo sin host y concurrencia; cada línea esperada aparece una vez. |
| Reemplazo del nombre | Nativo y Swift retienen el mismo inode; el ocupante nuevo no cambia. |
| Enlace duro tardío | Un segundo nombre para el inode bloquea append y `clear`; ninguno de los dos nombres cambia. |
| Fallo parcial | El archivo queda en cuarentena y `clear` fallido no oculta la evidencia visible. |
| Apertura inicial fallida | Un symlink no recibe escritura; UI indica pendiente; recuperación segura escribe cada línea anterior y posterior una sola vez. |
| Borrado antes de recuperar | La cola se vacía y la línea borrada no reaparece. |
| Disco lleno al recuperar | `ENOSPC` inyectado deja el sink en cuarentena y UI indica fallo. |
| Desborde de cola | El límite de 64 KiB no se supera y la recuperación posterior queda bloqueada con fallo visible. |

El ejecutable C adicional pasó ocho escritores concurrentes frente a veinte
truncados y fallo parcial con AddressSanitizer y UndefinedBehaviorSanitizer.
La proyección Swift pasó `-warnings-as-errors` en macOS; Swift se comprobó
para iOS `arm64e` y los dos objetos C/Objective-C se compilaron para iOS
`arm64e`. También pasaron `verify_eagle_diagnostic_logger.py`,
`verify_eagle_log_files.py` y el laboratorio productivo de referencia.
Son pruebas locales; no son un build completo de Eagle ni ejecución física.

## Bloqueos antes de promoverlo

1. El producto aún usa dos escritores y su `EagleAccessManager` llama a
   `globallogger.log(batch)`. La proyección omite ese puente completo; debe
   modificarse y verificarse sin alterar Prepare.
2. `LogsView` real no muestra `filePersistenceNotice` ni deshabilita compartir
   `eagle.log` cuando falta o el nombre apunta a otro inode. El estado
   observable probado existe solo en la proyección. `utils_log_file` tampoco
   entrega por sí mismo un fallo a la UI.
3. La cola previa a la primera apertura es volátil. Una terminación antes de
   recuperar pierde esos bytes; su estado solo es visible mientras la app
   vive. Hace falta una política productiva de aviso y conservación que no
   prometa un archivo completo después de una caída. La cuarentena tampoco
   repara el archivo parcial: debe presentarse como evidencia incompleta.
4. El worker de `getbmhash()` y los mensajes de kernelcache siguen usando
   `globallogger.log`. No se demostró que esas llamadas lleguen al mismo sink
   sin cruces de aislamiento de actor ni pérdida del aviso de error.
5. El descriptor C queda abierto por la vida del proceso para conservar los
   mensajes sin host. Falta decidir y probar el cierre controlado, el manejo
   de errores de cierre y el caso de más de una instancia de logger.

**Decisión:** mantener el candidato aislado. La prueba de laboratorio evita
el duplicado y el split en sus escenarios, pero integrar ahora dejaría una
promesa falsa sobre el archivo visible y una ruta de pérdida tras una caída.
No se afirma compatibilidad adicional con iOS 26 ni efecto en iPhone real.
