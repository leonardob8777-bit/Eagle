# Salida de dependencias Lara en Eagle — 15 de diciembre de 2026

## Objetivo de producto

Eagle debe conservar Prepare, Apply y Restore que funcionan hoy, mantener DarkSword y poder sostener su propio motor y sus servicios sin instalar ni actualizar Lara. El iPhone 16 Pro con iOS 18.6.2 tiene un reporte físico positivo de Aura Studio y Restore. Otro tester usó un IPA 1.0.7 (102) distinto del de esta rama y pudo activar Hide Island en una combinación que la versión pública marcaba como no compatible. El usuario aclaró después que no conoce con certeza el modelo, la versión de iOS ni el efecto de Apply o Restore. Ese reporte no se atribuye a iOS 26, a todas las superficies ni a la build 103.

## Estado medido

| Superficie | Estado | Consecuencia |
| --- | --- | --- |
| Dependencia de ejecución | No hay árbol `lara/`, `laramgr` ni `liblara` en las fuentes de producción; Eagle incluye su propia ruta DarkSword. | Lara no necesita estar instalada para ejecutar Eagle. |
| Origen del motor | DarkSword, VFS, sandbox, APFS y RemoteCall conservan código heredado de Lara y de otros contribuyentes. | La independencia de mantenimiento del motor aún no está terminada. Renombrar archivos no la logra. |
| Acoplamiento nativo | El registro de Prepare selecciona solo `EagleDarkSwordPrepareEngine`. El verificador `scripts/verify_eagle_engine_native_boundary.py` registró 381 llamadas `ds_*` en 15 archivos fuera del núcleo y su adaptador; tras aislar las cinco de `decrypt.m`, quedan 376 en 14 archivos. | Un segundo `ds_run()` aislado no sustituye todos los servicios que usa Eagle. La disminución cuenta llamadas directas, no elimina las dependencias indirectas de decrypt. |
| Datos anteriores | Persisten claves y rutas `lara.*`, `LaraCompleteStyles`, `LaraMatches`, `larafonts` y respaldos `.DO-NOT-DELETE-lara` para abrir o restaurar datos de usuarios existentes. | Quitarlas sin migración comprobada haría perder preferencias, recursos o Restore. |
| Identidad de instalación | `com.leonardobaptiste.laracustom` sigue siendo el identificador de la app. | Cambiarlo impediría una actualización normal y aislaría el contenedor de datos existente. |
| Atribución | README, créditos y avisos identifican a autores y procedencia. | Es información veraz que debe preservarse mientras se distribuye código derivado. |

El [inventario de referencias residuales](eagle-lara-residual-inventory-2026-12-15.md)
identifica cada lectura histórica, respaldo, nombre de instalación y crédito
que sigue presente en la aplicación.

**Corte de mantenimiento del 20 de diciembre:** la app Release build 103
compiló para `arm64e` y pasó `verify_no_lara_runtime_dependency.py --app`.
Ocho verificadores de PosterBoard, builder, colección de fondos, Passcode,
Dock y archivos de temas dejaron de consultar archivos `lara/` en commits antiguos y ahora
comprueban el código Eagle actual con fixtures de comportamiento y mutaciones
deliberadas. Aún hay 81 verificadores que consultan fuentes históricas de
Lara mediante Git; son referencias de prueba, no módulos que la app cargue.
Su migración debe conservar la cobertura original, especialmente en las rutas
nativas. El laboratorio `EagleVnodeReadAccess` aisló tres llamadas directas de
lectura en una rama experimental, pero todavía delega en DarkSword y no se
integró como prueba de independencia adicional.

`TweaksView` no tiene una entrada de navegación desde que Eagle sustituyó esa pestaña en `4f37b2e1` (agosto de 2026). Por ello `ota.m`, `screentime.m` y `findcachedataoff.m` son candidatos a uso inactivo en la interfaz actual, pero conservan rutas de producto para OTA, Screen Time y MobileGestalt. Borrarlos ahora impediría recuperar esas herramientas sin una nueva implementación. `decrypt.m` no es inactivo: además de App Decrypt, sus funciones de proceso sirven a Dock, Island, Aura, Styles y Wallpapers. DarkSword, PE y RemoteCall siguen activos en Prepare y los efectos. La limpieza de código nativo debe basarse en alcance funcional y pruebas de regreso, no solo en que el enlazador descarte un símbolo de la navegación actual.

La ruta OTA inactiva merece una puerta adicional antes de volver a exponerse:
`ota.m` reemplaza preferencias de catálogo y flags internos con escritura
atómica seguida de `chmod`, sin conservar ni verificar la clase de protección
del archivo original. `screentime.m` también restaura una copia mediante
`rename` y verifica propietario y modo, pero no esa clase. MobileGestalt y
Passcode activos escriben sobre el inode existente y no comparten ese
reemplazo. Antes de reabrir OTA o Screen Time hay que comprobar en dispositivo
la clase de protección, el resultado tras reinicio y Restore.

## Decisión sobre ClearSword

[ClearSword](https://github.com/TheRealClarity/ClearSword/blob/master/README.md) es un puerto del exploit de kernel que anuncia hasta iOS 26.0.1; esa cifra no amplía por sí sola la versión superior admitida por la ruta DarkSword actual de Eagle. Su [implementación A18 está comentada](https://github.com/TheRealClarity/ClearSword/blob/master/clearsword/poc.c#L238-L253), y su [API](https://github.com/TheRealClarity/ClearSword/blob/master/clearsword/poc.h) no proporciona RemoteCall ni los servicios de aplicación de Eagle. El repositorio público no declara licencia. La [integración en Dopamine 3.x](https://github.com/opa334/Dopamine/tree/3.x/Application/Dopamine/Exploits/ClearSword) tampoco presenta una ruta completa de Eagle para A18; el [soporte iOS 26 de Dopamine](https://github.com/opa334/Dopamine/blob/3.x/README.md) está limitado a A12/A13. No se incorpora ClearSword a producción con esta evidencia.

La [comparación fijada de W0lfSword y Cyanide](eagle-engine-alternatives-2026-12-15.md#comparación-fijada-de-w0lfsword-y-cyanide) tampoco encontró un reemplazo completo y probado de Prepare, VFS/APFS, RemoteCall y Restore de Eagle. Ambos conservan componentes o referencias de procedencia externa; sus licencias raíz no bastan para atribuir derechos a cada archivo heredado. Se mantiene la ruta DarkSword ya integrada mientras se valida cualquier alternativa en un laboratorio separado.

## Ruta de implementación sin regresión

1. Mantener la ruta DarkSword actual como referencia para combinaciones de dispositivo, sistema y función ya probadas. Registrar por separado Prepare, lectura/escritura real, efecto visible y restauración.
2. Mover consumidores de `ds_*` a contratos de capacidad de Eagle, cada uno con un adaptador DarkSword explícito. La selección debe cubrir el servicio completo, no solo el arranque de Prepare. Conservar ABI, orden y resultado de cada operación mientras se reduce el acoplamiento.
3. Para una implementación alternativa de DarkSword, exigir licencia y procedencia por archivo, ruta A18 funcional, offsets por build, KRW, VFS, sandbox, APFS, RemoteCall, ciclo de vida y restauración equivalentes. Crear un piloto aislado y desactivado por defecto antes de cambiar la selección de producción.
4. Si se habilitan dos motores, seleccionar uno antes de Prepare para una tupla exacta de modelo, build y capacidad. No intercambiar transportes de kernel ni intentar un fallback dentro del mismo proceso después de un fallo parcial. Una sesión incierta debe detener la operación y preservar su recibo de recuperación.
5. Mantener las lecturas de compatibilidad para instalaciones existentes y no crear nuevas escrituras bajo nombres Lara. Un inventario por ruta distinguirá migración, identidad, atribución y dependencia activa. Solo se retirará una ruta antigua cuando exista una migración probada de usuarios ya instalados.

## Criterio de cierre

La independencia de mantenimiento se declarará solo cuando los consumidores usen contratos Eagle, los servicios nativos tengan implementación y procedencia sostenibles, y las pruebas físicas de funciones y Restore cubran las tuplas anunciadas. El nombre Lara puede seguir apareciendo en una clave de migración, en la identidad histórica de instalación o en la atribución; eso no significa que Eagle dependa de Lara en ejecución.

`scripts/verify_no_lara_runtime_dependency.py` protege la ausencia de módulos ejecutables Lara en fuentes y en una app compilada; `scripts/build_ipa.sh` lo ejecuta antes de empaquetar. En el paquete revisa los comandos de carga de todos los archivos Mach-O, incluidos frameworks y extensiones, además de los nombres de componentes y enlaces simbólicos que salgan del paquete. Lee solo los cuatro bytes iniciales de cada archivo para seleccionar binarios. La prueba no acredita autoría independiente del código heredado.
