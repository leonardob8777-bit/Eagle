# Aura Studio 1.0.8 (122): intensidad, Dock Eagle y batería experimental

Base: `ec660681` (121), rama `fix/aura-eagle-20261226`.
Tag del ejecutable: `2026.12.26-aura-shadow-battery-dock-eagle`.

## Intensidad y presentación

Island, Dock, Icons y Battery tienen un único deslizador de sombra de
0–100%, con valores independientes. El control compartido muestra el
porcentaje en una cápsula, una barra más amplia y los extremos 0%/100%;
Dock Gallery e Island Gallery reciben también esta presentación.

Moverlo cambia la vista previa local. Apply captura el valor del borrador
antes de iniciar la operación y solo publica el valor activo tras una
respuesta verificada. Cero desactiva la sombra sin retirar el tema;
Restore conserva su función propia. El argumento nativo se configura en
el mismo worker y se restablece al salir; Gallery mantiene su intensidad
independiente. Al 100% se conserva la opacidad previa de Island y Dock.

Icons deja de ofrecer los presets de intensidad. Los borradores antiguos
conservan su opacidad equivalente al migrar al deslizador. Los nuevos
Apply usan la geometría Vivid y varían únicamente la opacidad. Los IDs y
perfiles activos antiguos siguen disponibles para Restore.

La navegación entre superficies queda bloqueada mientras un hijo está
aplicando; los hijos notifican su estado al contenedor. La vista previa
animada se pausa durante Apply.

## Dock Eagle

Nuevo modo Dock `40`, independiente del Eagle de Island `37`. Usa un
cuerpo blanco, puntos negros en movimiento por todo el contorno y sombra
negra cuya intensidad controla el deslizador. El modo es de paleta fija;
elegir un color cambia a Solid, igual que la política de modos existente.
Pulse continúa fuera del selector de Dock; Solid y Rainbow se conservan.

El generador local usa la forma CALayer real del Dock, incluido su
cornerCurve/radio y dimensiones fraccionales. Produce 48 imágenes
transparentes con puntos y una máscara blanca de preview; el conjunto
decodificado se limita a 32 MiB. Las imágenes no estiran la cápsula de
Island. La capa usa `resize` para preservar ambos extremos en dimensiones
fraccionales. La animación dura 2,4 segundos, incluye el cierre del bucle
y usa un fotograma estático con Reduce Motion.

Se conservan el orden, zPosition, tags y Restore anteriores. La ruta de
instalación verifica la configuración y presentación antes de sustituir
el par previo. No cambia la geometría de los otros modos.

## Battery experimental

Nueva pestaña embebida para iOS 17/18: Fill, Full, Neon y Numbers, color
de paleta y sombra 0–100%. Numbers intenta ocultar el dibujo y conservar
el porcentaje real; si no hay setter de texto admite el color nativo.
No se cambia el nivel, carga o salud de la batería. No se implementa el
reemplazo del icono por imágenes o diseños arbitrarios.

La nueva entrada `eagle_set_battery_aura_direct` utiliza los pares
getter/setter que exponga la vista de batería, snapshots propios y
lectura posterior. No utiliza la implementación antigua de subclases.
Si iOS ignora un cambio de dibujo se intenta restaurar el aspecto previo;
no se comunica éxito por haber cambiado solo una propiedad de modelo.
Las sesiones son nuevas y exclusivas; se revalidan salud, timeout y PID
en main antes de publicar el resultado. Un reinicio de SpringBoard
invalida el indicador activo. Restore procesa y verifica un snapshot por
paso e informa si quedan otros.

**No hay validación física de Battery en iOS 17/18.** El probe opcional
contra `_UIBatteryView` real del Simulator iOS 26.5 encuentra los pares de
modelo fill/body/percentage, pero el color de dibujo no sigue los setters
(`fillModel=1 fillDrawn=0 bodyModel=1 bodyDrawn=0`). La restauración del
probe sí se leyó correctamente. Es evidencia de una limitación en ese
entorno, no una prueba de funcionamiento en 17/18; la admisión no se
amplía a iOS 26/27.

## Terminus

Se revisó de forma informativa el [PR 15 de Terminus](https://github.com/Revealer-team/Terminus/pull/15),
abierto y sin fusionar en la consulta, head
`ae75bf8d2dc953b8dfd2ffc2cd852a90fe83aeb0`. Su autor anuncia pruebas de
getpid y overlay en `iPhone16,2` / `24A446`. No se integra en 122 ni se
extrapolan esos resultados a las funciones de Eagle u otros dispositivos.
DarkSword y los límites de admisión existentes se conservan.

## Validación y entrega

- Release arm64e compilado; identidad `app.eagle.personalization`, versión
  1.0.8 y build 122. Empaquetado con firma ad hoc, validación ZIP y los 20
  archivos exactos de licencia/créditos. Conserva tres advertencias previas
  de aislamiento de actor en WalletThemeCatalog, GalleryLight y CardSkin;
  el build no activa Swift 6 como modo de lenguaje.
- Opacidad de producción: 2.100 casos por configuración C (-O0/-O2), cero
  exacto, paridad al 100%, aislamiento entre hilos/superficies y reset.
- Feedback de Aura: 185.866 resultados y 759.594 eventos ordenados en
  Debug/Release, incluidos errores, Restore y estado parcial.
- Dock: fixture UIKit con geometrías reales CALayer, presentación,
  fotogramas, extremos fraccionales, Reduce Motion, fallo/rollback y
  opacidad 0/50/100. Instalador medido: 157/180 llamadas UI y 63/64 cleanup.
  El fixture sustituye el descubrimiento por candidatos locales; no
  ejecuta toda la envoltura en SpringBoard.
- Battery: fixture con candidatos UIKit locales, snapshots, setters
  ignorados, fallback de texto, Restore parcial y fallos. Máximos medidos
  86/180 UI y 42/64 cleanup; feedback/PID/salud/timeout: 192 casos y tres
  mutaciones rechazadas. Typecheck Swift 6 del módulo aprobado.
- Pasan las comprobaciones de modes/policy/color/preview, migración de
  Icons, cuatro pestañas, geometría de Island y staging de Dock iOS 16/26.
  La captura del control en claro/oscuro utiliza el componente SwiftUI
  de producción. No se ejecutó Apply en un dispositivo físico.

El manifiesto de entrega en `build/` registra commit y SHA-256 del IPA y
del archivo de fuentes. La aplicación de los efectos de 120 fue
confirmada por el usuario; las novedades de 122 requieren prueba física.

IPA: `build/Eagle-1.0.8-122-Aura-Shadow-Battery-Dock-Eagle.ipa`.
SHA-256: `0b75026f2165fab2a70ceaaf9d21292bc93624e2e2085f57956914445888f9dd`.
El archivo `Eagle-1.0.8-122-Aura-Shadow-Battery-Dock-Eagle-source.zip`
se genera mediante `git archive` del commit registrado en el manifiesto.
