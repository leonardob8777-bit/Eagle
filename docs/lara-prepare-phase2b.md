# Lara: integración de Prepare, fase 2b

## Evidencia previa y alcance

El usuario confirmó kernel, VFS y sandbox verdes en `iPhone17,2 / 24B156` y
`iPhone19,3 / 24A446`. El diagnóstico recibido de Eagle 1.0.8 (124), generado el
27 de diciembre de 2026, contiene en el primer dispositivo `vfs_init ready=1`,
listado raíz, overwrite de dos temporales propios, lectura POSIX de ocho bytes y
sandbox con resultado PASS. Esto acredita la prueba aislada 2a, no el nuevo flujo
Prepare ni los efectos de Eagle.

La admisión inicial de 2b queda limitada a esas dos parejas exactas con iOS 27.
Se conservan la prioridad de DarkSword y las rutas exactas de Terminus. Los
motores existentes y el trabajo previo de Duo no se modifican.

## Flujo integrado

1. `EagleLaraKernelRoute` selecciona la ruta `lara / fullPrepare`.
2. `EagleLaraPrepareEngine` obtiene el perfil firmado con el actualizador
   existente, entra por `lk_init` y comprueba lectura/escritura/restauración.
3. La sesión de lara permanece abierta tras el éxito; los fallos de entrada o
   comprobación la cierran.
4. El protocolo opt-in `EaglePrepareCompatibilityAccess` permite al manager
   verificar el perfil aplicado a esa misma sesión. No ejecuta la resolución de
   offsets ni la captura de kernelcache de DarkSword.
5. La pantalla espera VFS verificada antes de abrir sandbox. Un fallo de perfil,
   VFS o sandbox no muestra la preparación como completa.
6. Las operaciones posteriores usan exclusivamente el shim público de lara,
   con reserva del acceso nativo y serialización. Un resultado de compatibilidad
   de una generación anterior no puede validar una sesión nueva.

El bridging header importa solamente `LaraKRW/lk_shim.h`, que no importa
`LaraKRW_prefix.h` ni los headers crudos del motor. El shim adapta la lista de
archivos a un tipo propio de su API y libera la lista nativa.

La prueba aislada también reserva el acceso nativo y queda deshabilitada si
Prepare está trabajando o conserva una sesión preparada: no debe llamar
`lk_fini` sobre la sesión que usa Prepare.

## Límites de las capacidades

- `writeFile` usa origen temporal propio y `overwritefile`; requiere destino
  existente y no puede ampliarlo. No usa `vfs_write`, que no está implementada.
- Tamaños de archivos accesibles se consultan primero mediante POSIX para no
  depender de que una ruta concreta siga en ncache.
- El adaptador no ofrece ASLR ni captura legacy de kernelcache. La elevación
  está deshabilitada en el motor existente y no se anuncia como disponible.
- Lara no ofrece RemoteCall de SpringBoard. El manager impide entrar con lara
  en los coordinadores de RemoteCall de DarkSword. Que Prepare termine no es
  validación de Dock, Island, Aura ni de otro efecto; esos renderizadores
  necesitan su integración y sus pruebas propias.

## Verificación local

Pasaron las comprobaciones de host siguientes. Usan stubs para las operaciones
nativas; ninguna ejecuta el motor de kernel en el Mac:

- `scripts/verify_lara_prepare_routing.py`
- `scripts/verify_lara_prepare_engine.py`
- `scripts/verify_prepare_engine_compatibility.py`
- `scripts/verify_prepare_view_provider_admission.py`
- `scripts/verify_prepare_view_busy_gate.py`
- `scripts/verify_eagle_hybrid_prepare_sequence.py`
- `scripts/verify_prepare_engine_components.py`
- `scripts/verify_prepare_cleanup.py`
- `scripts/verify_prepare_native_lease_handoff.py`
- `scripts/verify_prepare_actor_boundary.py`
- `scripts/verify_vfs_prepare_reset.py`

El shim también pasó revisión de sintaxis con clang para `arm64e / iPhoneOS`.
No se ejecutaron los verificadores de Terminus. Los checksums de las fuentes de
los motores existentes se comparan contra el estado previo a esta integración.

## Prueba física pendiente

Instalar el IPA de prueba, abrir Eagle en una sesión nueva y pulsar directamente
**Prepare iPhone**, sin ejecutar antes la tarjeta aislada. Mantener Eagle abierto
hasta el resultado y generar el Diagnostic report mediante **Create**, tanto si
termina como si falla. Verificar en ambos dispositivos la ruta `lara`, el flujo
completo perfil → VFS → sandbox y que las operaciones de archivos retienen la
sesión. Todavía no hay resultado físico de Prepare 2b en esta entrega.

El IPA usa `EAGLE_TEST_IPA` para omitir la bienvenida y el override de compilación
`CURRENT_PROJECT_VERSION=125`; no cambia el número declarado en el proyecto.
Se conserva el IPA de la prueba VFS anterior (124).

## Artefacto local

- IPA: `build/Eagle-Test-Lara-Prepare-125.ipa`
- Identidad: `app.eagle.personalization`, Eagle 1.0.8 (125).
- SHA-256: `527ac1cdada3af63f1d76464ec56e89d6de8250649501ba2ade7c627497232d7`.
- Build Release: **BUILD SUCCEEDED**; empaquetado y firma ad hoc verificados.
- Arquitectura `arm64e`, sin `libgrabkernel2.dylib` y sin componente ejecutable
  de la aplicación lara externa; comprobación de dependencia local PASS.
- El binario conserva `_ds_run`, `_lk_ds_run`, `_lk_prepare_selftest`,
  `_lk_access_profile_ready` y `_lk_access_vfs_overwritefile`.
- Los 716 archivos de código fuente coinciden con la instantánea tomada al
  comenzar la compilación final. Las fuentes protegidas no cambiaron respecto
  a la instantánea previa; los cambios no confirmados de Duo se conservan.

El cliente de perfiles se declaró `nonisolated` y `Sendable` (su dependencia de
red es inmutable) para usarlo desde el worker de Prepare sin añadir avisos de
concurrencia. Permanecen los avisos anteriores del catálogo Wallet, la galería,
CardSkin y una variable sin uso en el actualizador de perfiles.
