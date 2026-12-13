# Live Icons: preparación de reemplazos y estado del transporte

Rama experimental: `experiment/live-icons-readback`. No amplía la matriz de
iOS ni declara probado el efecto visual en un iPhone.

## Riesgo confirmado por la ruta de código

`eagle_apply_live_icon_theme` borraba el override previo de cada icono antes
de leer/decodificar el archivo sustituto. Un archivo ausente, inválido o no
transferible dejaba borrado el override anterior sin haber instalado otro.
Además, los bucles seguían intentando iconos después de que `RemoteCall`
quedara marcado como no saludable o agotara el tiempo.

## Cambio experimental

- Un icono sin entrada de tema sigue restaurándose mediante la limpieza
  existente.
- Si sí tiene entrada, el override anterior se conserva hasta que la imagen
  sustituta esté preparada en SpringBoard. Solo entonces se limpia y se
  intenta instalar la nueva.
- Los bucles de forma y tema dejan de enviar trabajo cuando el transporte
  indica fallo. No se intenta liberar imágenes remotas mediante un canal
  enfermo; esas referencias pueden persistir hasta que SpringBoard termine.

El fixture `verify_live_icon_native_preflight.py` compila las dos funciones
nativas reales con un transporte local simulado. Comprueba reemplazo válido,
restauración explícita de un icono sin tema, archivo ausente, fallo de
decodificación, fallo de transporte y parada del bucle de formas. Las pruebas
Swift existentes conservan el orden del flujo y el contrato del adaptador.

## Límite pendiente

`eagle_push_live_image` todavía cuenta el envío del setter como aplicado sin
leer la imagen efectiva por icono. En el Simulator iOS 26.5 existe un selector
`-[SBIconView overrideImage]`, pero su presencia no demuestra que responda en
iOS 26.0 físico ni que coincidir el puntero baste para probar el resultado
visual. La limpieza inmediatamente anterior a un setter que falle también
puede dejar un icono sin override. Se necesita una transacción de lectura y
recuperación por icono, con presupuesto remoto y prueba en dispositivo, antes
de afirmar que cada imagen quedó aplicada o restaurada.
