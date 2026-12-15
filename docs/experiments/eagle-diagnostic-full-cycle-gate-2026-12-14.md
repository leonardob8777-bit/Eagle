# Logger Swift y escritores nativos: ciclo completo de laboratorio

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-diagnostic-single-owner-product-2026-12-14`, desde
`65d8a87a`. No se cambió `EagleSources`, la compatibilidad ni el IPA.

## Invariantes necesarias para un dueño único

- Una instancia posee el archivo actual y dicta el orden de append, clear,
  sincronización y cierre. Native y Swift no vuelven a abrir el mismo nombre
  por separado; el primer native log no puede adoptar un ocupante posterior.
- Una línea DarkSword se persiste una vez y se entrega a Prepare/UI una vez.
  El callback visual no debe volver a escribirla. Una línea sin host aún debe
  conservarse en el archivo o informar explícitamente que no se pudo.
- Rotación al inicio, captura stdout/stderr, filtros, `clear()`, cierre y
  reapertura conservan el comportamiento existente. Un fallo parcial o de
  `close` no se convierte en éxito ni inicia un segundo descriptor incierto.
- La ruta de `getbmhash()` y los logs de captura de kernelcache que vienen de
  un worker deben entrar al mismo sink síncrono sin tocar estado UI aislado.
  La presentación se entrega al actor principal; no basta con silenciar las
  33 advertencias actuales de Prepare.

## Prueba con fuentes reales

`python3 -B scripts/lab_diagnostic_full_cycle.py` compila el
`EagleDiagnosticLogger.swift` y `EagleLogFiles.swift` productivos, más las
funciones reales extraídas de `darksword.m` y `utils.m`. Solo redirige la
búsqueda de Documents a una carpeta temporal y usa un callback C→Swift de
prueba; no invoca DarkSword, `ds_run`, kernel, RemoteCall ni Prepare físico.

Pasaron tres procesos descartables:

| Caso | Resultado observado |
| --- | --- |
| Callback equivalente al productivo | Rotación, captura de stdout, borrado, stop/reopen y escritura sin host funcionan; cada línea DarkSword con host aparece **dos veces** en el archivo, una por su FD nativo y otra por `logger.log()`. |
| Callback solo visual | Los mismos ciclos funcionan; cada línea DarkSword con host aparece una vez en archivo y llega a UI. La línea sin host sigue persistida por el escritor nativo. |
| Primer open nativo tardío | Tras sustituir `eagle.log` antes del primer log nativo, el callback solo visual llega a UI, pero el escritor nativo abre el sustituto. `logger.clear()` sigue controlando su inode anterior y no modifica el sustituto. |

El caso visual usa `logger.logs.append()` directamente en la proyección; no es
una API productiva ni tiene política de orden, filtros o notificación de fallo.
El caso tardío demuestra que cambiar únicamente la entrega visual sería una
corrección incompleta. El [laboratorio previo](eagle-diagnostic-native-owner-gate-2026-12-14.md)
ya observó duplicación y split con un descriptor que modelaba el Swift; este
nuevo fixture lo confirma con el logger Swift real y su ciclo de captura.
La compilación del fixture usó `-warnings-as-errors`; también pasaron
`verify_eagle_diagnostic_logger.py`, `verify_eagle_log_files.py` y
`git diff --check`. No se repitió el build iOS arm64e porque el producto no
cambió en esta rama.

## Decisión de integración

No se promovió el callback solo visual a `EagleSources`. Haría falta entregar
a ambos escritores nativos una capacidad del mismo dueño de archivo, eliminar
su apertura independiente por pathname y disponer de un resultado de escritura
para que UI no anuncie una persistencia fallida. Después habría que ejecutar
los mismos escenarios con las funciones productivas transformadas, incluida
concurrencia, fallo parcial, cierre ambiguo, restauración del nombre, worker
de `getbmhash()` y pérdida del host. El fixture actual no prueba esos caminos
ni reemplaza la prueba física de Prepare y lectura del archivo en iPhone.
