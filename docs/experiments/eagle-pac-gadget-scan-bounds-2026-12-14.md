# Límite de lectura del gadget PAC

El candidato original se probó en `experiment/eagle-pac-gadget-scan-bounds`
desde `2e3f4c97`; quedó revalidado sobre la integración `951ca517` en
`experiment/eagle-pac-recovery-bridge-2026-12-14`. No cambia Prepare,
`remotepac`, la firma PC/LR, matrices ni compatibilidad declarada.

`findpacia()` recorría 4 KiB desde la dirección de un símbolo mediante
`memcmp` directo. Si el símbolo está a ocho bytes del final de una región
legible, la primera comparación de doce bytes llega cuatro bytes a una página
inaccesible y puede cerrar Eagle antes de iniciar el helper PAC. El escaneo
ahora copia los 4 KiB con `vm_read_overwrite` sobre el propio task y busca en
el buffer local. Si la lectura completa falla, lee candidatos de doce bytes
por separado y termina en el primer candidato ilegible. Conserva el mismo
patrón de tres instrucciones, alineación de cuatro bytes y ventana de 4 KiB.

`verify_pac_gadget_scan_bounds.py` ejecuta el cuerpo real de `findpacia()`
contra páginas creadas con `mmap`: símbolo ausente, patrón dentro de una
región de lectura/ejecución, patrón anterior a una página `PROT_NONE`,
candidato que cruzaría esa página, patrón que cruza dos regiones legibles y
dirección inválida. Ejecuta asimismo la función anterior desde `2e3f4c97`
sobre la página guardada y captura `SIGBUS` antes de probar que el candidato devuelve
cero en ese mismo caso. Compila además el fixture con el SDK iOS para
`arm64e-apple-ios16.0`.

La primera versión intentó `mach_vm_read_overwrite`; esa API está excluida del
SDK iOS y la prueba de sintaxis la rechazó. El candidato usa
`vm_read_overwrite`, que
pasó tanto el fixture macOS como la compilación de sintaxis iOS. Pasaron
además las pruebas de asignación PAC y del límite de fuentes nativas.
Sobre `951ca517`, también pasó la compilación Release iOS sin firma de la app
como Mach-O `arm64e`; el bundle conserva `libxpf` sin `libgrabkernel2`.

Este fixture no ejecuta `findpacia()` en un iPhone ni demuestra que el task
local pueda leer el segmento de Swift en todas las builds. Si esa lectura
falla en un dispositivo, el resultado es cero y Prepare se detiene antes de
crear el hilo PAC; no se debe ampliar soporte por esta prueba. Los problemas
de terminación del helper, respuesta Mach, `EXC_GUARD` y vnode permanecen.
