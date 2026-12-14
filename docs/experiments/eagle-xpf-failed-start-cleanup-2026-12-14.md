# Cierre de XPF tras un inicio fallido

## Alcance y evidencia

La biblioteca distribuida `EagleSources/lib/libxpf.dylib` conserva SHA-256
`e87d0469bc542e1403531cf7d4f027335d514882c78b5a80cb750c5e6f310a30`.
Se revisaron sus dos slices `arm64` y `arm64e` con
`xcrun otool -tvV -arch <arquitectura>` y se compararon las rutas relevantes
con [XPF histórico, `xpf.c` en `ae75f785`](https://github.com/opa334/XPF/blob/ae75f785408f0ed9a7d8bdaa677023c9573fde90/src/xpf.c).
Esta comparación del código de inicio y cierre no identifica de forma
reproducible la revisión exacta que produjo el dylib.

En ambas arquitecturas, `xpf_start_with_kernel_path` guarda el descriptor
obtenido por `open` en `gXPF.kernelFd`, llama a `fstat` y guarda el resultado de
`mmap` en `gXPF.mappedKernel`. Las salidas por error de apertura, mapeo, Mach-O,
base, punto de entrada o versión escriben un error y retornan sin llamar a
`close`, `munmap` ni `xpf_stop`. En esos casos la llamada posterior a
`xpf_stop` cierra el descriptor si es no negativo, libera el mapeo y los
campos de descompresión o secciones que existan, y pone `gXPF` a cero. La
desensambladura también muestra que cada liberación de puntero está condicionada
por su valor. Tras `mmap == MAP_FAILED`, `xpf_stop` intenta `munmap(-1, size)`;
esa llamada falla sin liberar otro mapeo, y el cierre del descriptor continúa.
El mensaje se obtiene **antes** de cerrar el estado.

| Momento del error | Estado observable | Resultado del nuevo cierre |
| --- | --- | --- |
| `open` | `kernelFd == -1` | No cierra un descriptor ajeno; limpia estado global. |
| `mmap` | Descriptor abierto; `mappedKernel == MAP_FAILED` | `munmap` inválido no libera memoria ajena; cierra el descriptor. |
| Carga o selección Mach-O | Descriptor y mapeo presentes; descompresión posible | Cierra los recursos almacenados en `gXPF`. |
| Base, entrada o versión | `kernelContainer` y algunas secciones presentes | Libera los campos registrados en `gXPF`. |

Se añadieron cierres en **las cuatro entradas directas** de Eagle:
`init_offsets`, `verifykernoffsets`, `resolvekernoffsets` y
`getmacprocenforceoff`. Se mantiene la misma salida de error y no se publica
ningún offset nuevo en la ruta fallida. No se modificó el dylib ni la admisión
de sistemas o dispositivos.

## Comprobaciones

- `scripts/verify_xpf_failed_start_contract.py` fija el hash y comprueba la
  desensambladura de las dos arquitecturas, además de las cuatro ramas de
  error de Eagle. Un cambio del dylib exige repetir la revisión.
- `scripts/verify_xpf_startup_lifecycle.py` compila y ejecuta el cuerpo real
  de `init_offsets` con una entrada XPF instrumentada: éxito, repetición,
  fallo parcial y reintento. Antes del parche, su nueva aserción de cierre
  fallaba; después pasa.
- `scripts/verify_kernelcache_startup_identity.py` confirma que las rutas que
  rechazan caché ajena no entran en XPF, mientras que el fallo de XPF sí se
  cierra. `scripts/verify_kernelcache_resolve_identity.py` comprueba cierre,
  lectura previa del error y conservación de preferencias en el fallo, seguido
  de importación o captura que puede volver a resolver offsets.

Estos fixtures sustituyen XPF por dobles instrumentados al ejecutar los
llamadores; la prueba del dylib es análisis estático de su binario iOS. No
demuestran consumo de memoria real ni resultado de Prepare en un iPhone.
La compilación Release sin firma con destino genérico iOS y `ARCHS=arm64e`
terminó con código 0; `xcrun lipo -archs` del ejecutable resultante dio
`arm64e`. No se generó IPA.

## Límites pendientes

El `Fat *candidate` que XPF crea antes de buscar una slice ARM64 queda en una
variable local hasta hallar la slice. Si no la encuentra, `xpf_stop` no puede
liberar ese objeto: corrige descriptor, mapeo y descompresión, pero **no toda
fuga de esa ruta**. Corregirlo exige fuente y procedencia reproducible del
dylib o un reemplazo validado, además de pruebas con imágenes reales.

XPF no comprueba el resultado de `fstat` antes de usar `st_size`, ni asegura
que el archivo mantenga sus bytes entre `mmap` y lectura. Un archivo cambiado
o truncado puede producir otro tipo de fallo, incluso señal, que el nuevo
cierre no alcanza. La API por pathname aún permite una sustitución entre el
preflight de Eagle y `open`; sigue vigente el estudio de
[descriptor verificado](eagle-xpf-verified-fd-feasibility-2026-12-14.md).
Tampoco se ha demostrado que sus entradas globales admitan dos operaciones
XPF simultáneas. La compatibilidad iOS 26, la extracción correcta de offsets
y los efectos físicos requieren pruebas de dispositivo por build y modelo.
