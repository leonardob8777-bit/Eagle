# Validación combinada del parser y la salida de decrypt

Rama aislada `experiment/eagle-decrypt-valid-macho`, basada en `feda9b97`.
Contiene los cambios de rechazo de páginas cifradas incompletas (`316f8174`)
y FAT recursivo (`ac286397`). La ruta de integración permanece sin editar.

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
