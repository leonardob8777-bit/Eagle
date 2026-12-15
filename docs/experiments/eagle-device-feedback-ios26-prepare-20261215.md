# Informe comunicado: Prepare en iOS 26

El 15 de diciembre de 2026, el usuario informó que **Prepare funcionó en
iOS 26**. Esta es una prueba física comunicada, distinta de la comprobación
local de compilación o de la admisión que muestra la app.

El usuario cree que el equipo del tester era un iPhone 15 Pro Max o un iPhone
14 Pro Max; **no confirmó cuál**. Tampoco constan la versión y build exactas
de iOS 26, el IPA/build instalado, un diagnóstico de las etapas de Prepare ni
los logs del dispositivo. Por ello, no se atribuye el resultado a iOS 26.0,
26.0.1 ni a un modelo concreto, y no se afirma que cada etapa interna haya
sido leída independientemente.

Prepare correcto no demuestra por sí solo que Dock, Island, Aura, Card,
Passcode o video se apliquen y restauren. El renderer de Dock/Island sigue
cerrado fuera de iOS 17/18 en el código actual; cualquier ampliación requiere
validar host, efecto visible y Restore en la misma combinación de dispositivo
y build. La preferencia separada para ocultar Island conserva su ruta actual
y su resultado visual en iOS 26 sigue pendiente de prueba.
