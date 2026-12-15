# Entrada real de XPF: contrato del binario y prueba histórica

Fecha: 14 de diciembre de 2026. Rama aislada
`experiment/eagle-xpf-real-input-2026-12-14`, desde `65d8a87a`.
Continúa la [auditoría previa de XPF y el diario](eagle-xpf-journal-path-audit-2026-12-14.md).
No sustituye `libxpf.dylib`, no cambia Prepare, offsets ni vnodes, y no genera
IPA.

## Qué acepta el XPF empaquetado

`scripts/lab_xpf_historical_real_input.py` fija SHA-256
`e87d0469bc542e1403531cf7d4f027335d514882c78b5a80cb750c5e6f310a30`
del dylib de Eagle. En su slice arm64e comprobó `LC_BUILD_VERSION` de iOS,
las exportaciones `xpf_start_with_kernel_path`, `gXPF` y `xpf_stop`, y la
ausencia de `xpf_start_with_kernel_fd`. La desensambladura de esa entrada
muestra `open(path, O_RDONLY)`, guarda el FD en el comienzo de `gXPF`, y luego
llama a `fstat` y `mmap`. Un probe C separado enlazó con el **dylib incluido**
como Mach-O iPhoneOS arm64e y quedó con referencia dinámica a `gXPF`; puede
consultar `fstat(gXPF.kernelFd)` después de `xpf_start` y antes de `xpf_stop`.
Se compiló y enlazó, pero no se ejecutó en iPhone.

`dlopen` del mismo dylib desde macOS rechazó su plataforma iOS. Tampoco es
una biblioteca de iOS Simulator. Por eso no se atribuye una ejecución de la
interfaz empaquetada a las pruebas locales. El [header histórico](https://github.com/opa334/XPF/blob/ae75f785408f0ed9a7d8bdaa677023c9573fde90/src/xpf.h)
y su [implementación](https://github.com/opa334/XPF/blob/ae75f785408f0ed9a7d8bdaa677023c9573fde90/src/xpf.c)
confirman una entrada por pathname en aquella revisión; la observación del
binario empaquetado se basa en sus propios símbolos e instrucciones. La
paridad de ABI anterior no identifica la revisión exacta que lo generó.

## Ejecución de la interfaz histórica

Se reconstruyó **fuera de Eagle** el commit XPF
[`ae75f785`](https://github.com/opa334/XPF/tree/ae75f785408f0ed9a7d8bdaa677023c9573fde90)
con ChOma `b1a4f2de`. El fixture verifica esos commits y que no haya cambios
en sus fuentes rastreadas, luego ejecuta `make output/macos/libxpf.dylib`.
La [licencia raíz de XPF](https://github.com/opa334/XPF/blob/ae75f785408f0ed9a7d8bdaa677023c9573fde90/LICENSE.md)
es MIT; la [auditoría previa](eagle-xpf-journal-path-audit-2026-12-14.md)
registra también los avisos de `decompress.c` y ChOma que habría que conservar
en cualquier fork distribuido. Nada de ese código se incorpora aquí.

La prueba llama a `xpf_start_with_kernel_path` **real de esa reconstrucción**
con un Mach-O ARM64 sintético de 32 bytes. Como no es un kernel completo, XPF
devuelve `Failed to find kernel base`. Antes de `xpf_stop`, el FD de `gXPF`
seguía abierto y permitía leer los 32 bytes; después de una sola llamada a
`xpf_stop`, `fstat` devolvió `EBADF`. Cada caso corre en un proceso descartable:

| Caso | FD que XPF histórico abrió |
| --- | --- |
| Normal | Inode y bytes de A. |
| Nombre A→B→A | Inode y bytes de B durante su apertura; el nombre público vuelve a A. |
| Clon `fclonefileat` desde FD de A | Inode y bytes del clon privado aun después de sustituir el nombre público y escribir C sobre A. |

Comando de reproducción después de clonar y fijar esos dos commits fuera de
Eagle: `python3 -B scripts/lab_xpf_historical_real_input.py --historical-source <ruta-XPF>`.
El script imprime cuatro `PASS` y un `LIMIT`. El clone y la lectura se probaron
en APFS de macOS, no en un iPhone; la imagen pequeña no mide memoria,
almacenamiento ni batería de un kernelcache real.

## Decisión para la ruta de producto

Leer `gXPF.kernelFd` después del retorno puede detectar que XPF abrió otro
inode, incluso cuando un chequeo anterior y otro posterior del pathname ven
A. Debe hacerse antes de liberar `gXPF`: `xpf_stop` cierra el FD y pone a cero
el estado global. Una lectura posterior **no protege el parser**: XPF ya hizo
`mmap` y pudo procesar B antes de que Eagle observe su FD; una imagen mala
puede fallar o cerrar el proceso. Tampoco garantiza bytes inmutables dentro
del mismo inode ni autentica que la imagen coincida con la build del iPhone.

La ruta candidata más estrecha sigue siendo una instantánea privada creada
desde el FD validado, una reserva XPF exclusiva, comparación del FD realmente
abierto antes de persistir offsets, identidad de kernel por modelo/build,
diario durable y Restore comprobable. Un fork que ofrezca entrada por FD
eliminaría la segunda apertura por nombre, pero requiere origen reproducible,
avisos de licencia completos y paridad de resultados en imágenes reales.
El binario incluido no ofrece esa API. Sin la prueba del dylib **incluido** en
iPhone con imagen válida, ni recibos de identidad y restauración por build,
no se conecta este probe a Prepare ni se declara compatibilidad nueva.
