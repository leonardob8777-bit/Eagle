# Gate actual del diagnóstico de dueño único

Fecha: 15 de diciembre de 2026. Rama aislada
`experiment/eagle-diagnostic-next-cut-20261215`, desde `444f04bb`.
Este cambio actualiza solamente un laboratorio y su fixture. No modifica
`EagleSources`, Prepare, Restore, la compatibilidad ni un IPA.

## Evidencia repetida en la base actual

`python3 scripts/lab_diagnostic_full_cycle.py` compiló el logger Swift real y
los escritores nativos extraídos. Confirmó dos copias de una línea DarkSword
en producción. Quitar solo la escritura Swift del callback dejó una copia,
pero el archivo se dividió entre dos inodes cuando el escritor nativo abrió
el nombre después de reemplazarlo.

`python3 scripts/verify_eagle_diagnostic_logger.py` pasó el ciclo de
stdout/stderr, rotación, borrado, parada, reapertura, límites de UI y rutas
bloqueadas con el logger real. Ese gate no demuestra un único escritor porque
no ejecuta el puente completo con los escritores nativos.

El candidato de dueño único había quedado desfasado: buscaba
`func log(_ message: String)` y el servicio actual usa
`nonisolated func log(_ message: String)`. Se actualizó la proyección para
conservar el método `nonisolated` real, derivar de él solo la presentación del
callback y proyectar `clearWithResult()` actual. El fixture ahora compila
`Logger.swift`, `getbmhash.swift` y las preferencias reales; únicamente
redirige la instancia global al directorio temporal del proceso de prueba.

`python3 scripts/lab_diagnostic_single_sink_candidate.py` pasó en macOS:

- Puente real de Prepare y `getbmhash` desde un worker: una línea por mensaje
  en UI y archivo. Tras `stopcapture()`, el puente y el escritor nativo sin
  host aún escriben una vez en el descriptor retenido por el candidato.
- Callback nativo, stdout/stderr, rotación, borrado, parada, reapertura y
  concurrencia; sin duplicados ni líneas intercaladas en los casos medidos.
- Sustitución del nombre, enlace duro tardío, segunda instancia, fallo de
  escritura parcial, apertura inicial fallida, recuperación y límite de cola.
  Los casos inciertos conservan el aviso visible y bloquean más mutaciones.
- Una terminación antes de recuperar la cola en memoria pierde esos bytes;
  el fixture confirma esa limitación. La proyección Swift pasó el typecheck
  iOS arm64e y los objetos C/Objective-C se compilaron para iOS arm64e.

## Decisión

**No promover aún el candidato a producción.** `EagleAccessManager` sigue
llamando `globallogger.log(batch)` tras la escritura de `pe_log`, y tanto
`pe_log` como `utils_log_file` aún abren `eagle.log` por nombre con
descriptores propios. `LogsView` comparte la ruta sin comprobar que el archivo
pertenece al logger o que las líneas estén persistidas. La proyección sí
expone `filePersistenceNotice`; la vista real todavía no lo consume.

El descriptor C permanece abierto durante la vida del proceso. La prueba
cubre el `close()` normal del `FileHandle` Swift al detener la captura, pero
no inyecta un cierre ambiguo ni define un cierre final controlado. El estado
de la cola pendiente solo existe en memoria y no puede prometer recuperación
tras una caída. Falta integrar el puente de callbacks, todos los escritores,
el estado visible y una política de cierre como un solo cambio revisable,
con pruebas de fallo de cierre y de restauración de los logs. Estas pruebas
locales no demuestran comportamiento físico ni compatibilidad adicional en
iOS 26.
