# Styles: rutas de descriptores de fondos

Un fixture del código anterior reprodujo que `restoreDescriptors` aceptaba un
enlace simbólico en el componente `descriptors`: al restaurar, borró un archivo
sentinela fuera del árbol de PosterBoard y escribió allí el reemplazo. El
resultado se reprodujo en macOS con rutas de prueba; no se observó en un iPhone.

`snapshotDescriptors`, `restoreDescriptors` y `removeTrackedDescriptors` ahora
comprueban la forma de la ruta, cada componente mediante `lstat`, los enlaces
dentro del árbol y el UUID descubierto para el contenedor real de PosterBoard.
Las rutas históricas que empiezan por `/var` se operan mediante `/private/var`.
Restore valida todos los destinos y árboles antes del primer borrado; Remove
conserva como no resuelta cualquier ruta que no supera la validación. El flujo
de instalación write-only con `.Trash` no llama estos métodos de recuperación.

`verify_style_descriptor_path_safety.py` pasó en la integración: restauración
legítima, contenedor ajeno, metadatos ausentes, enlaces en padre e hijo, dos
raíces con una insegura, rutas `..` y destinos conflictivos. También pasó
`verify_style_descriptor_removal.py`. La comprobación por ruta deja una ventana
entre `lstat` y las operaciones de `FileManager`; una mutación concurrente
puede cambiar el destino. Un fallo de E/S después del primer borrado aún puede
dejar Restore parcial. La lectura de Snapshot sigue usando pathname después
de comprobar metadatos. Estas pruebas no prueban confinamiento atómico,
restauración en iOS ni efectos visibles en SpringBoard.
