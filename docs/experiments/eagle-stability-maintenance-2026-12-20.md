# Eagle: estabilidad de Island e independencia de verificadores — 20 de diciembre de 2026

## Corte y alcance

La rama `feature/eagle-stability-independence-next-20261220` parte de
`integration/eagle-stability-2026-12-13` en `d910b938`. Las ramas públicas,
experimentales y el checkout visual original permanecen intactos. Este corte
no cambia DarkSword, RemoteCall, PAC, EXC_GUARD, los proveedores alternativos
ni las puertas de versión y dispositivo.

## Fallos reproducidos y corrección

- La Galería Island trataba una respuesta de red válida como fallida cuando
  no podía crear o escribir su caché. Ahora valida HTTP, tamaño y esquema,
  muestra los temas y considera la persistencia un paso opcional. El fallback
  sigue leyendo solo una caché acotada y validada.
- Un refresco sin red podía mostrar temas guardados y borrar el aviso de error,
  como si la actualización hubiera tenido éxito. El resultado de carga
  identifica `network` o `cache`. La pantalla muestra un aviso localizado y
  «Reintentar» cuando usa caché o falla. Si ya hay temas en memoria, un
  fallback más viejo no reemplaza la colección ni la selección. Una respuesta
  fresca sí actualiza ambas. La cancelación no publica un estado nuevo.

La caché no escribible permite usar la respuesta validada en esa sesión; no
garantiza que esos temas estén disponibles sin conexión al reabrir la vista.

## Independencia de mantenimiento

Los verificadores de catálogo Dock, filtro y favoritos Island, acceso a la
pantalla Passcode y rutas de archivos dejaron de consultar `git show` sobre
archivos `lara/`. Usan referencias locales o contratos del código Eagle,
conservando los casos de comportamiento y las mutaciones negativas. La
comprobación Passcode ahora exige por separado que Apply y Restore pasen por
Prepare antes de acceder a los archivos; también verifica que la copia previa
de Apply preceda a las escrituras.

El recuento directo de scripts `verify_*.py` con la cadena `lara/` pasó de 85
en `d910b938` a 80 en este árbol. Otros verificadores y helpers Island siguen
consultando el historial: el trabajo de independencia de mantenimiento no
está terminado. Los nombres históricos de datos, la identidad de
actualización y la atribución siguen siendo necesarios para usuarios actuales.

## Evidencia y límites

Pasaron los 70 casos de admisión de Prepare, la comprobación de ausencia de
componentes Lara ejecutables en fuentes y los verificadores focales de Island,
Dock, Passcode y archivos. Island cubrió 528 combinaciones de red/caché,
incluidas caché inaccesible, respuesta inválida, error de cancelación
inyectado y fallback; su flujo cubrió refresco, reintento, selección,
solapamiento y cancelación real en Debug y Release. La localización
EN/ES/ZH/RU/VI pasó sus pruebas focales. La revisión independiente de la
ruta Island no encontró otra regresión concreta.

La pasada final de `scripts/verify_release_suite.py` terminó **431/431** con
ocho exclusiones explícitas, registradas en
`build/release-95-checks/run-vdg6k0n1`. La compilación Release para iPhoneOS
terminó sin firma con un ejecutable `arm64e`, Eagle 1.0.7 build 103, SHA-256
`bf52244828826f1d19f1e821e88fd7a72eb21fe1264f31cd91dab717954ce22b`.
La app compilada pasó `verify_no_lara_runtime_dependency.py --app`; no enlaza
`libgrabkernel2.dylib`. No se creó IPA en este corte.

Estas pruebas no demuestran Apply o Restore visible en un dispositivo. Las
puertas estrictas de PAC, limpieza EXC_GUARD y respaldo histórico de Passcode
permanecen pendientes según la matriz de compatibilidad. La contención de
mutaciones PosterBoard se mantiene.
