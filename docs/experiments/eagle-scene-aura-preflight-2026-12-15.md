# Escenas: Aura no admitida antes de Prepare

Fecha: 15 de diciembre de 2026. Este corte mantiene cerrada la puerta de
efectos Dock, Island y Aura en iOS 26.

## Hallazgo

La ejecución de Escenas exigía `dsready` si una escena guardada contenía Aura,
aunque el renderer de la versión, el canal de funciones o el hardware ya
descartaran esa Aura. Una escena compuesta solo por Aura en iOS 26 quedaba
pendiente y sugería Prepare; una escena mixta podía aplazar sus componentes
que sí fueran viables. Tras Prepare, el ejecutor habría omitido Aura sin
enviar la llamada nativa.

Ahora el ejecutor comprueba versión, canal y hardware Island antes de devolver
`pending` por falta de Prepare. La puerta de la escena pide `dsready` para
Aura solo cuando esos checks permiten intentarla. El acceso de Styles,
configuración Dock e iconos conserva sus requisitos originales. Una escena
pendiente de una versión anterior se reevalúa con estas reglas al reabrir
Eagle; una Aura no admitida queda como `skipped` al ejecutarse y la escena
puede finalizar. Si otro componente sí necesita Prepare, el reporte pendiente
mantiene todos los componentes en `pending`. Para una Aura no admitida en ese
momento, el detalle explica que Eagle volverá a comprobar su elegibilidad al
continuar la Scene y que todavía no envió ningún cambio. Esto importa si el
usuario cambia de canal mientras la Scene espera: un `skipped` anticipado
podría contradecir la aplicación posterior. La Scene completa permanece en
cola para continuar después de Prepare sin perder el orden de sus componentes
viables. El reporte final sustituye ese estado pendiente por `skipped`,
`applied`, `failed` o `pending` según el resultado real del ejecutor.

## Pruebas

`verify_eagle_scene_aura_pending_gate.py` compila el cuerpo real de
`hasRequiredAccess` con las políticas y modelos de producción. Pasó los casos
iOS 26 con Aura sola, iOS 17 y 18 con/sin Prepare, Island sin hardware admitido,
Tint fuera/dentro del canal Laboratorio y escenas mixtas que todavía necesitan
acceso para Styles o Dock layout. En esas escenas mixtas verificó Aura
`pending` con aviso de reevaluación junto a Style/Dock layout `pending`,
incluido el cambio Advanced a Laboratory mientras espera Style. El verificador también fija que el ejecutor
retorna `skipped` por versión, canal u host antes de poder retornar `pending`
y antes de preparar una sesión remota.

Pasaron además `verify_stored_theme_values.py`,
`verify_gallery_session_lifetime.py`, `verify_prepare_support_description.py`,
`verify_ios26_passive_readiness.py` y
`verify_eagle_custom_media_crossflow.py` en la rama aislada. Estas pruebas
no aplican efectos en hardware. La build iOS combinada se registra por
separado.
