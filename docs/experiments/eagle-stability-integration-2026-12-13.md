# Integración de estabilidad: estado y próximos recibos

Rama: `integration/eagle-stability-2026-12-13`, derivada de
`experiment/eagle-native-clean-teardown` (`b61fbf85`). Las ramas originales
siguen disponibles. Este registro distingue cambios integrados, riesgos
hallados y pruebas que requieren un dispositivo físico.

## Cambios integrados

- El control de ASLR lee los flags de `launchd` con resultado comprobable,
  exige que el offset coincida con la versión de iOS, compara el valor previo
  antes de escribir y exige lectura posterior exacta. Un override distinto,
  incluso dentro del rango habitual, se rechaza antes de acceder a `launchd`.
  Tools indica estado desconocido o error cuando no puede comprobarlo. Véase
  [la revisión ASLR](eagle-aslr-verified-2026-12-13.md).
- La [sonda offline de símbolos de iOS 26](ios26-renderer-diagnostic-2026-12-13.md)
  registra versión, build y hashes de los binarios suministrados, junto con
  métodos de instancia candidatos de Dock y clases de Island. Solo lee archivos
  locales. Los ejecutores de efectos de iOS 26 permanecen cerrados.
- El [firmador PAC](eagle-pac-early-failures-2026-12-13.md) limpia el hilo si
  falla la asignación de su pila y devuelve un fallo reconocible cuando falta
  el gadget o no se puede crear el hilo. Tres consumidores de RemoteCall y la
  ruta de bloque XPC rechazan resultados inválidos antes de usarlos.
- [ASLR se despacha por la capacidad del motor seleccionado](eagle-aslr-engine-capability-2026-12-13.md).
  Un motor sin esa capacidad no entra en DarkSword a través de Tools. Al
  instalar otro motor se invalida `dsready` hasta completar un nuevo Prepare;
  el adaptador actual serializa entre sí las lecturas y cambios de su caché C.
- La [escritura comparada de 64 bits](eagle-checked-write64-2026-12-13.md)
  aporta una primitiva comprobable con fixture nativo, todavía sin llamadores
  de producción. No convierte una mutación incierta en un rollback seguro.
- La [captura de kernelcache](eagle-kernelcache-capture-engine-gate-2026-12-13.md)
  rechaza resultados nulos o centinela de búsqueda de vnode antes de acceder
  al kernel; conserva el flujo válido existente.
- La [resolución de offsets](eagle-kernelcache-runtime-identity-2026-12-13.md)
  exige una identidad de modelo y build válida y terminada antes de iniciar XPF
  o publicar preferencias. Si falta, informa fallo sin reutilizar una identidad
  guardada de otra captura.
- La [limpieza de borradores multimedia](eagle-media-orphan-pruning-2026-12-13.md)
  recorre la carpeta temporal sin materializar toda la lista y limita a ocho
  eliminaciones por pasada, conservando el recurso fuente entregado por Fotos.
- La [restauración de Passcode](../passcode-original-restore.md) comprueba todas
  las copias originales y destinos seleccionados antes de la primera escritura.
  Evita una restauración parcial cuando ya existe una copia dañada o un archivo
  ilegible; una carrera o fallo posterior todavía se informa como parcial.
- Los [controles de restauración de Card](eagle-card-vfs-backup-restore-2026-12-13.md)
  reconocen copias visibles solo mediante VFS, igual que la ruta de aplicación.
  La lectura completa y la comprobación posterior a la escritura siguen siendo
  obligatorias antes de declarar una tarjeta restaurada.
- Los [reportes pasivos para iOS 26](ios26-passive-test-readiness-2026-12-13.md)
  incluyen la etapa Prepare y sus banderas locales de offsets, sandbox, sesión y bloqueo remoto
  sin iniciar una sonda de SpringBoard ni desbloquear Apply.
- La [extracción de `.tendies`](eagle-tendies-streaming-extract-2026-12-13.md)
  procesa entradas grandes en bloques y publica el archivo solo tras comprobar
  tamaño y CRC; conserva permisos equivalentes a la escritura anterior.
- El [constructor de fondos](eagle-wallpaper-jpeg-pixels-2026-12-13.md) genera
  JPEG con el tamaño en píxeles solicitado, evitando multiplicarlo por la escala
  de pantalla. El fixture decodificó fotogramas fijos y de video y pasó en
  un Simulator iOS 26.5 ya iniciado.
- La [ruta experimental PosterBoard](eagle-alternative-access-routes-2026-12-13.md)
  permite intentar fondos `.tendies` en iOS 26.1+ con KAMUI, App Group efectivo,
  prueba de lectura/escritura y restauración selectiva. Conserva DarkSword en
  26.0/26.0.1 y no modifica Prepare, RemoteCall, Dock ni Island. La firma
  predeterminada no incluye un App Group y la ruta aún no tiene prueba física.
- La [recuperación de la concesión KAMUI](eagle-kamui-crash-recovery-2026-12-13.md)
  repara al abrir Eagle un enlace temporal interrumpido. Exige respaldo real y
  objetivo con formato de contenedor; conserva enlaces desconocidos y archivos
  en conflicto, y verifica el directorio restaurado. Una carrera entre procesos
  que compartan el App Group sigue fuera de la garantía local.

## Riesgos nativos abiertos

| Ruta | Hecho observado | Cambio completo necesario antes de integrarlo |
| --- | --- | --- |
| `TaskRop/thread.m:threadsetstate` | Puede dejar `TH_IN_MACH_EXCEPTION` activado si falla `thread_set_state`; en éxito borra un bit que pudo estar activado originalmente. `thread_set_options` no informa si la escritura de 16 bits funcionó. | Guardar el valor original; lectura, comparación, escritura y restauración comprobadas; distinguir éxito, fallo limpio y mutación incierta. Propagar el estado a los dos helpers de RemoteCall y al firmador PAC. |
| `TaskRop/pac.m:remotepac` y sus consumidores | Los fallos tempranos y los consumidores directos quedaron protegidos, pero `signState` todavía puede sustituir un fallo de firma por PC/LR sin firma y continuar. | Auditar la transacción PAC completa, verificar el cierre del hilo auxiliar y hacer fallar `signState` y todos sus llamadores ante un resultado incierto antes de modificar `threadsetstate`. |
| `TaskRop/thread.m:injectguardexc` y `clearguardexc` | Inyección y limpieza de `EXC_GUARD` usan escrituras sin resultado verificable. La limpieza devuelve `void`; sus llamadores pueden seguir con AST pendiente. | Recibos originales por hilo, escrituras comprobadas de 32 y 64 bits, restauración con lectura posterior y cuarentena sin reintento si el resultado es incierto, incluidos los caminos iOS 16. |
| `kexploit/pe/vnode.m` y `fetchkcache.swift` | El guard de punteros inválidos evita una búsqueda fallida, pero los vnodes no se retienen y `vn_fileunredirect()` no verifica la restauración. Se descarta el backup antes de que los llamadores resuelvan offsets. | [Recibo que abarque vnodes, copia, restauración, publicación y XPF](eagle-vnode-redirect-receipt-gate-2026-12-13.md); distinguir resultado limpio de estado de kernel incierto y conservar el respaldo hasta verificar offsets. |

Las auditorías aisladas `experiment/eagle-thread-options-restore` y
`experiment/eagle-guard-exception-verification` no modificaron código: un
parche local habría dejado consumidores capaces de continuar tras un fallo.
La expresión `ast &= ~AST_GUARD | 0x80000000` parece extraña, pero su OR no
cambia el resultado porque `~AST_GUARD` ya conserva el bit alto; no se debe
atribuirle un fallo por sí sola.

Los contratos de recuperación pendientes están descritos en
[recibos de `EXC_GUARD`](eagle-guard-exception-receipts-2026-12-13.md) y
[recuperación de `signState`](eagle-pac-signstate-recovery-gate-2026-12-13.md).
El laboratorio `experiment/eagle-pac-state-transaction` ya tiene un dueño de
hilo, puerto y pila con resultados firmado, rechazo limpio e incierto, además
de un recibo separado para opciones de thread y escritura comparada de 16
bits. Sus fixtures nativos pasaron. Falta conectarlos a Mach con confirmación
de vida/parada, cubrir los bloques de 32 bytes que escribe el transporte y
conservar los recibos inciertos fuera de la llamada.
El [plan previo a pruebas físicas](eagle-prephysical-readiness-2026-12-13.md)
separa la implementación nativa que falta de las pruebas finales por
dispositivo y versión.

## Verificación de la integración

La corrida completa posterior a la ruta PosterBoard y al ajuste de píxeles
terminó **326/326**, con ocho exclusiones declaradas. Incluyó ASLR, PAC,
galerías, almacenamiento, restauración y Simulator. El fixture de fondos usó
un Simulator iOS 26.5 ya iniciado (`EAGLE_TEST_SIMULATOR`): un arranque temporal
anterior agotó `bootstatus`, y otra corrida agotó `simctl spawn` durante la
inicialización de VideoToolbox/Metal. La corrida completa verde se hizo sobre
el commit previo a la recuperación de concesiones KAMUI.

Tras integrar esa recuperación pasaron `verify_kamui_lease_recovery.py`
(fixture real, sanitizers y sintaxis `arm64e`), las pruebas de ruta y diagnóstico
PosterBoard, seguridad, escritor, instalador `.tendies` y nombres nativos.
La compilación Release iOS sin firma del árbol integrado produjo un ejecutable
Mach-O `arm64e`. La sonda offline sobre Simulator iOS 26.5 (`23F77`) coincidió
con el inventario conservado, incluidos sus hashes. Ni estas comprobaciones
ni la compilación prueban Prepare, Apply, efecto visible o Restore en iPhone.

## Puertas que siguen pendientes

1. En un iPhone con **la build exacta de iOS 26.0/26.0.1**, registrar Prepare,
   el host real de Dock e Island, geometría y formato de la superficie; después
   probar Apply, lectura posterior, efecto visible y Restore por separado.
   El runtime Simulator 26.5 solo ofrece pistas de símbolos.
2. Para un motor alternativo completo, verificar procedencia y permiso de cada
   archivo y cubrir kernel, VFS, sandbox, RemoteCall, APFS y restauración bajo
   el contrato `EaglePrepareEngine`. Hoy solo está registrado DarkSword; la
   admisión de Prepare no prueba independencia ni efectos.
3. Repetir la aplicación y restauración de las funciones existentes en un
   dispositivo de control iOS 18 y en cada nueva combinación de modelo/build
   antes de abrir puertas generales. Un build `arm64e`, los mocks y un reporte
   de símbolos no acreditan estabilidad física.

No se generó IPA ni se ejecutó Prepare o un efecto en un dispositivo durante
esta integración.
