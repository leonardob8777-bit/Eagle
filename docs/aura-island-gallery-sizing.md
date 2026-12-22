# Island de Aura Studio: calibración de la forma aplicada

Candidato: Eagle 1.0.8 (110). Eagle Transfer permanece en 1.0.8 (107).

## Referencia física recibida

La build 109 utilizó una cápsula de 174 × 54,09 puntos. La captura enviada
por el usuario demuestra que quedó demasiado grande. Ese objetivo tomaba
el ancho del lienzo transparente de Gallery como referencia del cuerpo
visible; no equivalen.

Medición de las capturas, excluyendo el halo y con aproximadamente ±1 píxel
de incertidumbre por JPEG y antialiasing:

| Captura | Cuerpo visible | Equivalente a escala 3× |
| --- | --- | --- |
| `IMG_5885.jpg`, Gallery | 401 × 132 px | 133,67 × 44 pt |
| `IMG_5884.jpg`, Aura | 522 × 163 px | 174 × 54,33 pt |

Ambas imágenes tienen 1206 píxeles de ancho. La conversión a puntos supone
escala 3×; la comparación relativa en píxeles no depende de esa suposición.

## Corrección de 110

El nuevo objetivo compacto es **134 × 44 puntos, radio 22 puntos**, equivalente
a 402 × 132 píxeles a 3×: un píxel de diferencia de ancho respecto de la
referencia visible de Gallery. Es aproximadamente un 23 % más estrecho y un
19 % más bajo que el Aura de la captura anterior.

Se conserva el centro. Para el ancla de 134 × 39 puntos, el dibujo propio
añade cero puntos de ancho y cinco de alto. La función pura utiliza:

- Ancho: `max(134, bounds.width)`.
- Alto: `max(44, bounds.height + 5)`.
- Origen: centrado en los bounds recibidos.

Ya no suma 40 puntos al ancho nativo. Durante una actividad expandida se
conservan los insets del dibujo respecto del host; no se obliga al contenido
de iOS a permanecer en tamaño compacto.

El cambio de dibujo respecto de 109 se limita a esta función de geometría.
Se mantiene el UIView propio no interactivo, el orden detrás del contenido,
la neutralización del contorno nativo duplicado y el Restore por tags. El
rollback conserva el padre original del Aura al fallar un cambio a Gallery.
Los colores, animaciones, posiciones, preview, estilos y lienzos PNG de
Gallery mantienen su implementación. Tint sigue en su ruta anterior.

## Validación

Los verificadores compilan la función de producción y comprueban el tamaño,
centro, expansión y conservación de los modos de Gallery. El fixture UIKit
comprueba píxeles, contenido y toques por encima de Aura, eliminación del
contorno duplicado y restauración de jerarquías anidadas con el helper de
rollback real y adaptadores locales. Estas pruebas no ejecutan transporte
remoto ni acreditan el resultado físico de la build 110.

Pasan 15.048 casos de geometría y 6.355 casos UIKit, incluidos los píxeles y
el rollback. Pasan los contratos de dibujo iOS 16/26 y la identidad del
proyecto. La build Release arm64e 110 compila; el IPA pasa integridad ZIP y
firma ad hoc, y sus 49 secciones Mach-O con datos coinciden con el producto
recién compilado. Fuera de la función pura de geometría, el código nativo
es idéntico al de 109.

La prueba física pendiente consiste en instalar 110, usar **Restore → Apply**,
comparar el cuerpo visible con Gallery y comprobar música o temporizadores.
Instalar otra build por sí solo no redibuja el Aura que permanece activo en
SpringBoard. Los ancestros de iOS pueden imponer recortes que el fixture
aislado no reproduce.

El acceso, Prepare, PAC, EXC_GUARD y la limpieza de sesiones no cambian.
