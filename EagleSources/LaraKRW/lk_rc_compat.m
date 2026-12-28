// Implementacion de la categoria de compatibilidad (ver lk_rc_compat.h).
// Da a lk_RemoteCall los accesores de estado que el renderer de Eagle espera,
// leyendo los ivars que ya tiene el inyector de lara. No modifica el inyector.

#include "LaraKRW_prefix.h"   // RemoteCall -> lk_RemoteCall, _success/_creatingExtraThread visibles
#import "lk_rc_compat.h"

@implementation RemoteCall (LaraRendererCompat)

// El renderer usa creatingExtraThread SOLO como puerta de entrada: en sus 16
// usos siempre es `if (!proc.creatingExtraThread) return -N;` (nunca ramifica a
// logica que dependa del hilo extra). Significa "tengo una sesion capaz de
// correr ObjC remoto en el objetivo sin trabarlo". La ruta DarkSword marca
// _creatingExtraThread=true porque crea un hilo dedicado; la ruta iOS 27 de
// lara (Terminus sobre libkrw F2) lo deja en false por su propia contabilidad
// de hilos, aunque YA esta verificado que corre ObjC en SpringBoard y vuelve
// limpio. Por eso reportamos la validez de la sesion (_success, true solo si la
// init termino bien), que es justo la capacidad que el renderer quiere
// confirmar. Sin esto, iOS 27 daria -4 sin dibujar.
- (bool)creatingExtraThread { return _success; }

// "healthy" = la sesion es valida. lara mantiene _success mientras lo es.
- (BOOL)isHealthy { return _success; }

// lara no mide expiraciones por llamada (cada llamada remota lleva su propio
// timeout y devuelve estado). Reportar NO para no bloquear al renderer; si una
// llamada falla, se refleja en el valor de retorno del propio renderer.
- (BOOL)lastCallTimedOut { return NO; }

@end
