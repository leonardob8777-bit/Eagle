# Permisos de archivos ligados al motor seleccionado

## Hallazgo

`EagleFilePermissionsServices.live` conservaba una instancia fija de
`EagleDarkSwordFilePermissions`, aunque Prepare ya selecciona un
`EaglePrepareEngine`. File Manager e Icon Themes llamaban a ese servicio.
Después de instalar otro motor, el adaptador fijo podía consultar el estado
global de DarkSword en vez de una capacidad de la sesión seleccionada. El
adaptador nativo también solo conoce `ds_is_ready`, que no identifica por sí
solo la generación de Prepare de la aplicación.

## Corte aislado

`EaglePrepareEngine.filePermissions` es una capacidad opcional que por defecto
no existe. `EagleDarkSwordPrepareEngine` proporciona el mismo adaptador de
permisos que se usaba antes. `EagleAccessManager` expone la capacidad del
motor instalado solo cuando `dsready` indica que su primitiva pasó la
verificación de Prepare. El servicio resuelve esa capacidad al usarla; si
falta, devuelve un adaptador que rechaza los cambios de modo y propietario.
No se cambiaron las llamadas nativas, sus argumentos ni sus códigos de éxito.

El camino público DarkSword sigue admitido después de la verificación de
Prepare. Un motor sin capacidad de permisos no usa DarkSword por accidente.
La ruta de File Manager mantiene su recibo de la sesión VFS capturada; este
corte añade la comprobación del motor que atiende la mutación. No cambia las
matrices de dispositivos ni registra un motor nuevo.

## Verificación y límites

`verify_file_permissions.py` compila el servicio y los adaptadores reales con
una propiedad del manager extraída de producción. Simula Prepare pendiente,
motor sin capacidad, motor alternativo y DarkSword preparado. También conserva
los nueve casos de modo, quince de propietario y cinco del flujo de iconos.
Pasaron `verify_file_permissions_bindings.py`,
`verify_prepare_engine_components.py`, `verify_kernelcache_engine_capability.py`,
`verify_file_content_bindings.py` y `verify_file_manager_access.py`.

Los adaptadores APFS de DarkSword siguen ligados a su KRW global. Este cambio
no cierra esa sesión ni independiza RemoteCall, vnode, sandbox o el exploit.
El fixture usa funciones nativas simuladas; faltan build completo de la
combinación y prueba física de permisos con el motor actual.
