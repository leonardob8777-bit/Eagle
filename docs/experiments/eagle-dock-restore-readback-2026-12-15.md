# Dock Restore: falso éxito y veto de lectura recursiva

Este laboratorio caracteriza un fallo heredado. No modifica el motor ni
demuestra un fallo ocurrido en un dispositivo concreto. La rama de integración
permanece intacta.

## Hallazgo reproducible en laboratorio

`eagle_aura_remove_dock_overlay` envía `removeFromSuperview` sin comprobar su
resultado ni volver a leer el overlay. Después, el ramal `mode=0` de
`eagle_aura_install_dock` devuelve éxito si el transporte sigue sano. Un envío
fallido o aceptado sin efecto puede hacer que Swift anuncie «arte eliminado» y
borre el estado activo sin haber probado la eliminación. `git blame` sitúa el
comportamiento en agosto; no lo introdujo la integración de diciembre.

`python3 scripts/analyze_eagle_dock_restore_gap.py` extrae los helpers y el
ramal Restore reales y usa un transporte local simulado. Comprueba el caso
normal, un envío fallido, un envío aceptado sin efecto, la persistencia de cada
una de las dos etiquetas y el caso sin overlay. El resultado PASS significa
que el laboratorio reprodujo el **falso positivo actual**; no significa que
Restore esté corregido ni que el efecto físico esté verificado.

## Por qué no se integra el parche obvio

La fuente nativa registra un cuelgue físico r7 al enviar `viewWithTag:` al
`dockListView` de SpringBoard: el selector recorre recursivamente la jerarquía
privada. Añadir dos lecturas posteriores con ese selector repetiría la ruta
peligrosa. El presupuesto de llamadas limita el número, pero no el tiempo que
una sola llamada puede quedar atrapada.

La alternativa de inspeccionar `subviews` tampoco es segura sin más: la fuente
advierte que la lectura del array puede atrapar en iOS 18.6. Leer `superview`
desde el puntero del overlay después de eliminarlo requeriría retenerlo antes
para evitar usar un objeto ya liberado. Eso cambia el protocolo de llamadas
remotas y necesita una prueba física controlada. `eagle_main_read` tampoco
distingue por sí solo un retorno nil válido de un `remoteRead` final fallido:
`remoteRead64From` convierte este último en cero.

La solución necesita un recibo seguro de punteros propios, lectura posterior
acotada y fallo cerrado ante estado incierto, sin recorrer el Dock privado.
Hasta probar ese protocolo en dispositivo, no se declara Restore totalmente
verificado por el resultado cero del motor. Las propiedades de la capa base y
el aspecto visible requieren validación separada.
