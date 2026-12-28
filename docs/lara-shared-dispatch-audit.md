# Lara: auditoría de enlaces compartidos

Revisión de interfaces y callbacks de Tools, servicios de iconos, arranque,
FileManager, VarClean, Passcode y ajustes. Esta revisión no acredita efectos
nuevos en un iPhone ni paridad completa con DarkSword.

## Conexiones corregidas

- **Tools / Crash:** la vista llamaba directamente al `crashproc` global de
  DarkSword. Ahora pasa por una capacidad explícita de `EagleToolsAccess`, que
  comprueba el motor preparado al mostrar la acción y al ejecutarla. Una sesión
  lara, Terminus, desconocida o sin preparar no entra en esa función de DarkSword.
- **Iconos en vivo:** `EagleIconRuntimeServices` utilizaba `dsready` como señal
  suficiente de preparación. Ahora consulta `hasPreparedRemoteCallBackend`.
  La reserva y creación de sesión ya exigían el backend de DarkSword en el
  manager; la presentación de preparación coincide ahora con esa frontera.
- **Laboratorio y editor legacy:** importar, capturar, borrar kernelcache o
  editar offsets requieren la ruta DarkSword y un proveedor preparado
  coincidente, cuando existe. Las guardas están también en los callbacks de un
  editor ya abierto, no sólo en el enlace de navegación. La importación y captura
  reservan `EagleKernelCacheOperation` antes de despachar su worker, mantienen la
  reserva hasta consumir el resultado y vuelven a comprobar el proveedor antes
  de publicar `hasOffsets`.

Estas guardas no activan capacidades nuevas: impiden que la preparación de lara
se interprete como preparación de las operaciones exclusivas de otro motor.

## Clasificación de las APIs existentes de lara

Se leyeron únicamente los cuerpos de las APIs indicadas para distinguir stubs de
operaciones existentes. No se portó ninguna protección o mecanismo nuevo.

| API | Fuente | Estado comprobado |
| --- | --- | --- |
| `crashproc` | `LaraKRW/utils.m:874` | Stub data-only: informa que está deshabilitado y devuelve `-1`. No hay operación de datos que conectar. |
| `getaslrstate` | `LaraKRW/utils.m:675` | No es stub: consulta metadata mediante helpers de kernel. Su existencia no acredita una lectura ASLR verificada por el adaptador de Eagle. No se añadió un binding. |
| `toggleaslr` | `LaraKRW/utils.m:687` | Stub data-only: informa que está deshabilitado y devuelve `-1`. Eagle mantiene ASLR sin capacidad lara. |
| `sbx_gettoken` | `LaraKRW/pe/sbx.m:420` | No es stub: lectura de datos con helpers sellados. La ruta del adaptador ya existe; no hay una nueva prueba física de esta API. |
| `sbx_copytoken` | `LaraKRW/pe/sbx.m:531` | No es stub: copia de datos con helpers sellados. Puede devolver `NULL`; no acredita emisión de tokens. |
| `sbx_issue_token` | `LaraKRW/pe/sbx.m:580` | No es stub: utiliza la API de archivos de libsandbox del sistema y puede devolver `NULL`. No recurre a DarkSword. |
| `sbx_elevate` | `LaraKRW/pe/sbx.m:372` | Devuelve `-1` inmediatamente con aviso de deshabilitado. No se investigó ni reutilizó el cuerpo inalcanzable. |

Por tanto, **Crash, cambio ASLR y elevación siguen sin una capacidad funcional
lara**. No se añadieron wrappers que devuelvan éxitos ficticios. `sbxready`
acredita la fase de escape del proceso, no elevación a otro usuario ni emisión
correcta de un token para cualquier clase o ruta. La consulta/copia/emisión de
tokens debe conservar el resultado real de cada llamada. Los iconos en vivo
siguen necesitando un proveedor SpringBoard que lara no suministra.

## Usos que ya respetan la selección

- FileManager y la escritura de iconos usan VFS/overwrite del manager, que
  despacha al `prepareEngine` seleccionado.
- Las operaciones de archivos de Passcode también usan el manager. Los nombres
  históricos `darkSword` de esa frontera no significan una llamada C global a
  DarkSword. No se cambiaron los archivos de Card ni su comportamiento.
- Los tokens de Tools se solicitan a los adaptadores sandbox del motor elegido.
- VarClean usa POSIX/FileManager después del acceso sandbox; no invoca el motor
  DarkSword. Esta auditoría no cambia sus reglas de confirmación o borrado.
- El arranque legacy de `EagleApp` sigue bajo `!isunsupported()`, cuya evaluación
  de soporte legacy rechaza iOS 27. El `offsets_init` del manager está además
  limitado a la ruta DarkSword.

## Operaciones independientes del motor

`getuid`, `getpid`, URLs, preferencias de la interfaz, selección del icono de
Eagle y Keep Alive son operaciones del propio proceso o del sistema, no pruebas
de una sesión kernel. La invalidación de caché de iconos hace una petición XPC a
IconServices y registra su respuesta; no llama a las primitivas de DarkSword y
no convierte una petición enviada en efecto físico confirmado.

Pocket Poster y PosterBoard pertenecen a la revisión separada de Wallpaper.
No se revisaron ni modificaron aquí implementaciones de AppDecrypt, JIT,
cifrado, firmas, PAC o autenticación.

## Comprobaciones realizadas

- `scripts/verify_tools_access.py`: motor seleccionado, disponibilidad y
  ejecución de Crash confinadas a DarkSword, sin acciones nativas reales.
- `scripts/verify_icon_runtime_access.py`: disponibilidad del transporte en
  vivo, conservando el acceso sandbox de archivos en lara.
- `scripts/verify_legacy_engine_tool_dispatch.py`: admisión, reserva anterior al
  worker y guardas de callbacks legacy con proveedores extranjeros y estado
  obsoleto. No ejecuta el cálculo de offsets ni resolutores nativos.
- Revisión de sintaxis de las vistas, servicios y manager modificados, y
  `git diff --check`.

Todas estas comprobaciones pasaron. No se compiló la aplicación, no se generó
IPA y no se hizo commit en esta revisión. El fixture del verificador histórico
del editor se actualizó para reconocer la nueva admisión; no se ejecutó su
cuerpo de offsets como parte de esta auditoría.
