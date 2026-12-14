# Instantánea de XPF desde un descriptor validado: laboratorio

Fecha: 14 de diciembre de 2026. Rama aislada:
`experiment/eagle-xpf-fd-snapshot-lab`, desde `2e3f4c97`. No se modificó la
ruta de producción.

El kernelcache activo de Eagle está en Documents, expuesto por
`UIFileSharingEnabled` y `LSSupportsOpeningDocumentsInPlace`. El preflight de
`offsets.m` comprueba nombre y descriptor, pero cierra el descriptor antes de
`xpf_start_with_kernel_path`. El encabezado de `libxpf` no ofrece una entrada
por descriptor. En el binario arm64e incluido, esa función ejecuta `open` del
pathname con `O_RDONLY`, después `fstat` y `mmap`; el descriptor queda en
`gXPF.kernelFd` hasta `xpf_stop`. Una sustitución del nombre entre esas
aperturas aún puede llegar al parser.

La API pública [`fclonefileat`](https://developer.apple.com/library/archive/documentation/FileManagement/Conceptual/APFS_Guide/ToolsandAPIs/ToolsandAPIs.html)
recibe un descriptor de origen; el SDK iPhoneOS la declara desde iOS 10.0 y
Eagle tiene deployment target 16.0. Un [manual de Darwin](https://keith.github.io/xcode-man-pages/clonefile.2.html)
describe la clonación como atómica y copy-on-write, pero advierte que puede
fallar por volumen sin soporte, cambio de volumen o falta de espacio. La
instantánea tendría que crearse desde el descriptor validado hacia un nombre
exclusivo en Library privada, y XPF abriría ese nombre en vez de Documents.

`python3 scripts/lab_xpf_fd_snapshot.py` compila y ejecuta únicamente el
fixture macOS `scripts/fixtures/xpf_fd_snapshot_lab.c`. La llamada real
`fclonefileat` conservó los bytes del descriptor A tras reemplazar el nombre
compartido por otro archivo o un symlink. El archivo privado mantuvo los bytes
A incluso después de escribir en el inode anterior. Se repitió con cabeceras
IMG4, FAT y Mach-O. Las inyecciones `ENOTSUP`, `ENOSPC` y `EEXIST` no llamaron
al XPF simulado ni cambiaron la preferencia simulada; una colisión tampoco
borró el archivo preexistente. El fixture pasó el 14 de diciembre; no enlaza
`libxpf` de iOS ni prueba su ejecución en un iPhone.

Antes de promover esta ruta faltan un recibo para crear y limpiar el nombre
privado incluso tras cierre abrupto, la comparación del descriptor de XPF
con la instantánea, pruebas reales de `fclonefileat` en iOS 16, 18 y 26, y una
política para cuando la clonación falle. Reabrir Documents volvería a dejar
la ventana original; fallar cerrado puede impedir Prepare en un dispositivo
sin clonación o con poco espacio. Una copia en bloques desde el descriptor
preservaría la fuente correcta pero puede consumir tanto disco y energía como
el tamaño completo del cache, incluidos archivos legados mayores de 1 GiB.
Este laboratorio no cambia admisión, offsets, formatos ni efectos físicos.
