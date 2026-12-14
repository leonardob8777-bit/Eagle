# Rutas alternativas de acceso: alcance real por función

Revisión de fuentes públicas el 13 de diciembre de 2026. Esta matriz separa
acceso a contenedores, acceso al kernel y efectos dentro de SpringBoard. Una
versión anunciada por otro proyecto no constituye una prueba en Eagle. No se
incorporó código externo ni se abrió la puerta general de Prepare.

La integración actual registra sólo `EagleDarkSwordPrepareEngine` como motor
completo. `verify_eagle_engine_native_boundary.py` cuenta 381 llamadas directas
`ds_*` fuera de su adaptador en 14 archivos: 155 en RemoteCall, 53 en sandbox,
40 en VFS, 22 en vnode, 13 en APFS y 56 en utils, entre otras. El contrato
Swift de Prepare ya separa primitivas, VFS, sandbox, tokens, APFS y ASLR, pero
las operaciones nativas citadas aún usan estado DarkSword global. La
[evaluación del motor](eagle-native-engine-replacement-2026-12-13.md) detalla
la migración necesaria.

| Ruta y licencia declarada | Ventana o requisito declarado | Capacidad comprobable en la fuente | Falta para sustituir Prepare completo |
| --- | --- | --- | --- |
| Eagle/DarkSword actual, Eagle AGPL-3.0 | Matriz de Eagle: iOS 26.0/26.0.1 en hardware admitido; no A19/M5 MIE | Entrada kernel, primitivas y servicios heredados de Eagle, todavía sujetos a prueba por modelo/build | Los efectos Dock/Island en iOS 26 no tienen host, formato ni Restore físico verificados. |
| [Cyanide](https://github.com/kolbicz/Cyanide), raíz AGPL-3.0 | Su README limita DarkSword a 17–18.7.1 y 26.0–26.0.1, sin A19/M5 MIE | Cadena DarkSword con VFS, sandbox y RemoteCall en su propio proyecto | Es un fork de `darksword-kexploit-fun`, acredita ideas de Lara y no demuestra superioridad física en Eagle. Licencia y procedencia requieren revisión archivo por archivo. |
| [W0lfSword](https://github.com/kaffeindecaf/W0lfSword), raíz MIT con licencias de terceros reservadas | Su ruta kernel DarkSword acaba en 26.0.1 | KRW y escape sandbox integrados con Filza, utilidades de offsets | No es el Prepare de Eagle ni aporta su RemoteCall, Card, Dock/Island y restauración; la etiqueta MIT no cubre automáticamente los archivos heredados. |
| [KAMUI](https://github.com/murk-sus/kamui-escape), MIT | Trabajo dirigido a iOS 26.x y 27.0.1–27.2; la ruta principal exige App Group válido; cada build/firma necesita prueba | Extensión de lectura/escritura para contenedores MCM; demuestra MobileGestalt y descriptores PosterBoard en su aplicación | No es root ni exploit kernel. No ofrece KRW, offsets kernel, vnode/APFS generales ni RemoteCall/SpringBoard. |
| [Erosion](https://github.com/jailbreakdotparty/Erosion), GPL-3.0 | Su README enumera iOS 26.0–26.7.3 y 27.0–27.2.1, con funciones limitadas en iOS 26 | `worse_query` para ciertas rutas de contenedor y personalizaciones de archivo | Indica expresamente que esta vía no escribe MobileGestalt en iOS 26. No declara KRW, APFS ni RemoteCall; alcance por efecto y procedencia deben revisarse. |
| [3105](https://github.com/YangJiiii/3105), GPL-3.0 para partes originales y avisos de terceros | Enumera 26.0–26.6.1; exige firma empresarial y un bundle ID concreto para su flujo MobileHouseArrest | Gestor de datos, parches portables, temas de marcador y fondos PosterBoard en su entorno | No inyecta otros procesos ni ofrece el motor completo; sus condiciones de firma e identidad no se pueden trasladar sin más a la app comunitaria Eagle. |
| [clipwire](https://github.com/olaffx/clipwire), licencia de investigación restringida | Harness de iPhone 11/A13 con iOS 26.1 build `23B85` | Carreras y alias de páginas propios investigados en fuente | El README no demuestra lectura/escritura arbitraria del kernel, excluye A18/MIE y no autoriza incorporación general ni cubre servicios Eagle. |
| [PoCs iOS 27 en iPhone 17 Pro](https://github.com/SKVLENT/iOS27-Research-Exploits), licencia del repositorio por revisar | iPhone18,1/MIE, iOS 27.0.1 build `24A446` | Algunos fallos reproducidos, incluidos pánico de kernel y escape de contenedor | Su README afirma que no es cadena ni jailbreak; no demuestra KRW arbitraria, PAC/SPTM ni un motor para Eagle. |

La [nota de seguridad de Apple para iOS 26.1](https://support.apple.com/en-us/125632)
indica que corrigió `CVE-2025-43520`, la vulnerabilidad de escritura de kernel
empleada por la ruta DarkSword. Eliminar un `guard` de versión no reconstruye
esa primitiva. Un aviso de otra vulnerabilidad, como
[`CVE-2026-64747`](https://support.apple.com/en-us/128066), tampoco equivale a
un backend público con KRW controlada, cobertura de dispositivos, ciclo de vida
y servicios Eagle verificados.

## Expansión por función, sin prometer Prepare universal

1. Mantener DarkSword para sus combinaciones admitidas y no activar efectos
   SpringBoard iOS 26 por inferencia de símbolos. En 26.0/26.0.1 hay dos pruebas
   distintas: Prepare y, después, cada efecto Dock/Island con Restore.
2. Para funciones que sólo necesitan un contenedor, estudiar KAMUI o una ruta
   equivalente en un adaptador **separado** de `EaglePrepareEngine`. El primer
   candidato es PosterBoard `.tendies`; MobileGestalt y archivos MCM tienen
   alcances propios. Comprobar App Group de la firma, objetivo exacto, copia
   original, escritura, lectura posterior y restauración selectiva. Una
   extensión MCM nunca debe anunciar `dsready` ni habilitar RemoteCall.
3. Antes de importar archivos ajenos: inventario de procedencia y permiso por
   archivo, atribuciones, requisitos de firma y pruebas de fallo/rollback.
   Comparar mejoras nativas de Cyanide en un laboratorio aislado; no reemplazar
   en bloque el motor vigente ni ejecutar un segundo exploit automático.
4. Un motor completo nuevo necesita contexto nativo ligado al intento y a la
   sesión: KRW, identidad de offsets, VFS, sandbox, vnode/APFS y RemoteCall.
   Migrar cada consumidor global y probar cierre/cuarentena con fallos
   inyectados antes de registrar la ruta. Después medir Prepare, cada servicio,
   efecto visible y Restore en dispositivos y builds exactos.

**Resultado de esta revisión:** hay rutas públicas para ampliar una parte de
Eagle en versiones posteriores, especialmente contenedores y PosterBoard. En
las fuentes revisadas no hay un reemplazo completo de Prepare con evidencia
reproducible para iOS 26.1+ y hardware MIE. Es una conclusión acotada a estas
fuentes, no una afirmación de que ningún proyecto futuro pueda ofrecerlo.
