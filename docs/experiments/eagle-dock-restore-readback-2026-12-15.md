# Dock Restore: falso éxito y veto de lectura recursiva

Este laboratorio caracterizó un fallo heredado. El cambio de transporte de
Restore se prepara en una rama aislada; no demuestra un fallo ni una corrección
visual en un dispositivo concreto.

## Hallazgo reproducible en laboratorio

Antes del cambio, `eagle_aura_remove_dock_overlay` enviaba
`removeFromSuperview` sin comprobar su resultado ni volver a leer el overlay.
Después, el ramal `mode=0` de `eagle_aura_install_dock` devolvía éxito si el
transporte seguía sano. Un envío fallido o aceptado sin efecto podía hacer que
Swift anunciara «arte eliminado» y borrara el estado activo sin haber probado
la eliminación. `git blame` sitúa el comportamiento en agosto; no lo introdujo
la integración de diciembre.

`python3 scripts/analyze_eagle_dock_restore_gap.py` extrae los helpers y el
ramal Restore reales y usa un transporte local simulado. Comprueba el caso
normal, un envío fallido, un lookup o lectura fallidos, un envío aceptado sin
efecto, la persistencia de cada una de las dos etiquetas y el caso sin overlay.
El resultado PASS en la rama del cambio significa que **los fallos explícitos
del transporte ya no se anuncian como éxito** y que Restore sigue siendo
idempotente. El envío aceptado sin efecto todavía puede aparentar éxito.

## Alcance del cambio seguro

El helper devuelve `false` si falla el lookup o la lectura de su retorno; si
encuentra un overlay, devuelve el resultado de la llamada existente a
`removeFromSuperview`. Restore y Apply consumen ese resultado. La limpieza tras
un Apply fallido o una excepción sigue siendo un intento de mejor esfuerzo. No
se agregan consultas ni llamadas remotas, y la lectura con `remoteRead` conserva
el mismo valor de 64 bits que entregaba `remoteRead64From` cuando tenía éxito.

## Por qué falta la verificación visual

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
`remoteRead64From` convierte este último en cero. El cambio conserva por
separado el resultado booleano de ese `remoteRead` para el lookup existente.

La solución necesita un recibo seguro de punteros propios, lectura posterior
acotada y fallo cerrado ante estado incierto, sin recorrer el Dock privado.
Hasta probar ese protocolo en dispositivo, no se declara Restore totalmente
verificado por el resultado cero del motor. Las propiedades de la capa base y
el aspecto visible requieren validación separada.

## Revisión del candidato de lectura posterior

El candidato aislado `f7a3a4d3` añade dos consultas `viewWithTag:` tras
retirar los overlays. Además del cuelgue físico conocido de ese selector, su
fixture modela el fallo de lectura del retorno como `succeededOut = false`.
El `eagle_main_read` real puede dejar `succeededOut = true` cuando el dispatch
y la salud del canal pasan aunque `lastMainReturnReadSucceeded` sea falso.
En ese caso un retorno no leído podría parecer `nil` y certificar
incorrectamente la ausencia del overlay. El helper integrado sí comprueba
ese indicador en el lookup que ya existía. El candidato permanece aislado;
su fixture no prueba este fallo del contrato real.
