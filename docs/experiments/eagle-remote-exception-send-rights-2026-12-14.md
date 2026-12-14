# Derechos de los puertos de excepción de RemoteCall

Rama aislada `experiment/eagle-remote-exc-rights-audit-2026-12-14`, creada
desde `cd53b281` de integración. Esta revisión se limita a la limpieza de los
dos puertos locales creados por `createexcport()` en cada sesión RemoteCall.
No cambia el handler, la firma PAC, los offsets, las matrices ni la
cuarentena. No se generó IPA.

`createexcport()` llama a `mach_port_construct` con
`MPO_INSERT_SEND_RIGHT | MPO_PROVISIONAL_ID_PROT_OPTOUT`. Una prueba Mach
local del cuerpo real confirmó un send right y un receive right para el
nombre devuelto. `mach_port_destruct(..., 0, 0)` destruía el receive right,
pero dejaba un dead name; `srdelta=-1` consume también el send right
insertado y deja libre el nombre. La [definición de XNU](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/mach_port.defs)
indica que `srdelta` ajusta los user refs del send right.

Inventario de las 36 limpiezas en `RemoteCall.m`:

| Propietario | Sitios | Estado |
| --- | ---: | --- |
| Adquisición normal, antes de copiar los nombres a la sesión | 8 pares | Los fallos y la excepción local destruyen ambos puertos. |
| Adquisición iOS 16, antes de copiar los nombres a la sesión | 9 pares | Los fallos y la excepción local destruyen ambos puertos. |
| Teardown de la sesión | 1 par | Solo destruye los puertos si la sesión no está en cuarentena ni conserva un handler. |

Los cuatro nombres locales de puerto se obtienen únicamente de las cuatro
llamadas a `createexcport()` y se asignan a `_firstExceptionPort` y
`_secondExceptionPort` al final de la adquisición. No hay una llamada a
`mach_port_deallocate` ni a `mach_port_mod_refs` sobre esos nombres en
`RemoteCall.m`. Los usos intermedios son el registro del handler, recepción
de excepciones y lectura de la identidad del objeto; no cambian la
propiedad del nombre local. Todos los destructores correspondientes usan
ahora `srdelta=-1`.

`verify_remote_call_exception_port_rights.py` comprueba los 36 sitios y
ejecuta la función `createexcport()` extraída del código de producción con
Mach real en un proceso de prueba macOS. En esa prueba se sustituye por cero
solo la opción `MPO_PROVISIONAL_ID_PROT_OPTOUT`, no disponible en el SDK de
macOS; se conserva `MPO_INSERT_SEND_RIGHT`. Los fixtures de adquisición
normal e iOS 16 ejecutan sus bloques reales e inyectan fallos, y ahora
exigen `srdelta=-1` en cada limpieza. Pasaron asimismo la prueba de
identidad de puerto iOS 16, la limpieza de caché y la puerta de hash nativo
con el nuevo digest revisado.

**Límites:** el fixture Mach no ejecuta la instalación del handler remoto
en un iPhone. Si `mach_port_destruct` falla, el teardown actual puede perder
el recibo al poner el nombre en `MACH_PORT_NULL`; esta modificación no lo
resuelve. Tampoco demuestra que los hilos remotos hayan terminado ni que
los handlers iOS 16 se hayan restaurado. Estas condiciones deben seguir
bloqueando la declaración de una sesión completamente limpia.
