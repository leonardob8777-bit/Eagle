# Limpieza de borradores multimedia

La importación de video y la preparación de fotogramas compartían un problema
de recursos: cada operación construía una lista completa de la carpeta temporal
y podía borrar sin límite todos los borradores de sesiones anteriores. Un
reinicio tras muchas preparaciones interrumpidas podía añadir trabajo de disco
imprevisible justo al importar o aplicar.

Ambas rutas ahora recorren la carpeta sin materializar toda la lista y borran
como máximo ocho archivos o carpetas propios por pasada. La búsqueda sigue
recorriendo los nombres necesarios para no dejar siempre sin limpiar un
borrador situado detrás de muchos archivos ajenos. Sólo se aceptan nombres
propios con UUID, hijos directos del directorio temporal y el tipo de archivo
esperado; se conserva el archivo entregado por Photos aunque tenga un nombre
antiguo. Las pasadas siguientes pueden retirar los restantes.

Pasaron los fixtures de importación de video y de fotogramas con un límite de
un borrado por llamada, además de las comprobaciones de archivo activo,
enlaces simbólicos, recorte, opacidad y tamaño. Esta mejora no cambia la ruta
nativa de Apply/Restore ni prueba su efecto físico en SpringBoard.
