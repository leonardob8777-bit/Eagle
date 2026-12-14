# Validación combinada del parser y la salida de decrypt

Trabajo originado en `experiment/eagle-decrypt-valid-macho`, basada en
`feda9b97`, e integrado después en la rama de estabilidad. El experimento
combinó el rechazo de páginas cifradas incompletas y de FAT recursivo.

`scripts/verify_app_decrypt_valid_macho_output.py` compila y ejecuta el
`parse_macho` y el `decrypt_to_output` reales bajo AddressSanitizer y
UndefinedBehaviorSanitizer. Construye una imagen ARM64 thin con header de
64 bits, comandos `LC_SEGMENT_64` y `LC_ENCRYPTION_INFO_64` completos, segmento
`__TEXT` con tamaño de archivo y memoria coherentes, y padding hasta la región
cifrada. `cryptoff=0x4000` y `cryptsize=0x8000`; el FAT coloca esa imagen en
un slice ARM64 alineado a `0x4000`. Los dos formatos se parsean antes de
descifrar.

Al entregar ambas páginas desde memoria simulada, el fixture comprueba la
salida byte a byte, vuelve a parsearla y verifica `cryptid=0`, offsets y
comandos, header, padding y prefijo FAT conservados. Si se entrega la primera
página y falta la segunda, `decrypt_to_output` devuelve error sin llamar al
escritor para ninguno de los dos formatos. Pasó en esta rama.

La imagen es estructuralmente coherente para el parser de Eagle; el fixture
no demuestra que sea un ejecutable firmado, cargable por iOS o que la lectura
remota funcione en un iPhone. Tampoco convierte un resultado de build en una
prueba de exportación física. La validación de publicación a disco sigue
separada del mock del escritor usado aquí.

## Límites de los comandos Mach-O

El segundo cambio de esta rama exige que `sizeofcmds` quepa en el slice,
que los `ncmds` completos consuman exactamente esa región y que cada
`cmdsize` sea al menos el tamaño de `load_command` y no cruce el final de
los comandos. Los mínimos de `LC_SEGMENT` y `LC_SEGMENT_64` siguen
exigiéndose. Para FAT, el final de comandos se traslada al offset absoluto
del slice. Antes de borrar `cryptid`, `decrypt_to_output` vuelve a recorrer
los comandos con límites por resta y rechaza un buffer alterado después del
parseo; un error de ese recorrido no llama al escritor.
La integración también rechaza una región cifrada que comienza dentro de la
tabla de comandos; el fixture FAT conserva un slice válido y prueba ese
solapamiento malformado.

El fixture comprueba imágenes thin/FAT válidas junto con `ncmds` inflado,
`LC_SEGMENT_64` demasiado corto, `cmdsize=0`, `sizeofcmds` fuera del slice y
la corrupción del primer comando después del parseo. Este último escenario
prueba el límite del segundo recorrido sin asumir una mutación concurrente
concreta de iOS. El fixture de páginas existente se actualizó para el nuevo
campo de contexto. Los seis verificadores focalizados y la compilación
Release iOS arm64e sin firma pasaron después de este cambio.
