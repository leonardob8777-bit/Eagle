# Limpieza de borradores multimedia

La importación de video y la preparación de fotogramas compartían un problema
de recursos: cada operación construía una lista completa de la carpeta temporal
y podía borrar sin límite todos los borradores de sesiones anteriores. Un
reinicio tras muchas preparaciones interrumpidas podía añadir trabajo de disco
imprevisible justo al importar o aplicar.

El primer corte hizo que ambas rutas recorrieran la carpeta sin materializar
toda la lista y borraran como máximo ocho archivos o carpetas propios por
pasada. La búsqueda aún recorría todos los nombres, incluso después de muchos
archivos ajenos. Sólo se aceptan nombres propios con UUID, hijos directos del
directorio temporal y el tipo de archivo
esperado; se conserva el archivo entregado por Photos aunque tenga un nombre
antiguo. Con esa búsqueda completa, las pasadas siguientes podían retirar los
restantes.

**Actualización del 14 de diciembre:** la búsqueda misma tiene ahora un
límite de 256 entradas por pasada, además de los ocho borrados. Un tmp muy
poblado ya no puede convertir Importar o Apply en un barrido sin límite. Los
fixtures añaden 320 archivos ajenos y 20 borradores anteriores: una pasada de
10 entradas deja candidatos tardíos y otra de mayor presupuesto los retira;
la fuente de Photos y el borrador de la sesión actual permanecen. Cuando los
primeros 256 nombres son ajenos, los huérfanos posteriores pueden seguir en
tmp hasta que cambie la enumeración o el sistema limpie temporales. El límite
prioriza que la operación de usuario avance sin bloquearse.

Pasaron los fixtures de importación de video y de fotogramas con un límite de
un borrado por llamada, además de las comprobaciones de archivo activo,
enlaces simbólicos, recorte, opacidad y tamaño. Esta mejora no cambia la ruta
nativa de Apply/Restore ni prueba su efecto físico en SpringBoard.
