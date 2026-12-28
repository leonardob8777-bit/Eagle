import Combine
import Foundation
import UIKit

/// Isolated kernel read/write check backed by the sealed lara (libkrw) engine
/// (see EagleSources/LaraKRW/lk_shim.h). It is deliberately separate from
/// DarkSword and Terminus: passing it does NOT enable Prepare, Dock, Island,
/// Aura or file features — it only proves the lara engine can read/write kernel
/// memory and exercise its VFS + sandbox primitives on this exact device, then
/// closes its session.
@MainActor
final class EagleLaraKernelProbe: ObservableObject {
    static let shared = EagleLaraKernelProbe()

    @Published private(set) var running = false
    @Published private(set) var verified = false
    @Published private(set) var failure: String?
    @Published private(set) var kernelBase: UInt64 = 0
    /// Stage 2a: VFS (read/write) + sandbox escape. nil until the kernel check
    /// passes and the prepare check has run.
    @Published private(set) var prepareVerified = false
    @Published private(set) var prepareFailure: String?
    /// RemoteCall: the capability Dock/Island/Aura/Live Icons need. Checked by a
    /// separate, opt-in button so a RemoteCall failure never hides the kernel +
    /// VFS greens. nil until runRemoteCall() has run.
    @Published private(set) var remoteCallVerified = false
    @Published private(set) var remoteCallFailure: String?
    /// Aura: the first REAL visual effect over lara (a glow on the Dynamic
    /// Island). The renderer reporting the painted surface only means "applied
    /// with no error"; the true proof is what the tester SEES, so the card asks
    /// them to confirm.
    /// auraApplied = renderer returned the painted-surface bitmask (Island bit
    /// set), not 0; auraConfirmed = the tester's own eyes
    /// (nil until they answer); auraFailure = a plain message if it couldn't run.
    @Published private(set) var auraApplied = false
    @Published private(set) var auraConfirmed: Bool?
    @Published private(set) var auraFailure: String?

    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    nonisolated private static func prepareStageName(_ code: Int32) -> String {
        switch code {
        case -1: return "kernel no listo"
        case -2: return "VFS no inició"
        case -3: return "listado VFS de raíz"
        case -4: return "sobrescritura VFS y verificación temporal"
        case -5: return "escape de sandbox"
        default: return "desconocida"
        }
    }

    nonisolated private static func remoteCallStageName(_ code: Int32) -> String {
        switch code {
        case -1: return "kernel no listo"
        case -2: return "proceso objetivo no hallado"
        case -3: return "no se pudo entrar al proceso (RemoteCall init)"
        case -4: return "la llamada remota no coincidió"
        case -5: return "entró a SpringBoard pero la llamada ObjC falló"
        case -6: return "el motor funciona (backboardd) pero SpringBoard no respondió esta vez; reintenta"
        default: return "desconocida"
        }
    }

    // Tester-facing (English): why a session to SpringBoard could not be opened.
    nonisolated private static func auraOpenMessage(_ code: Int32) -> String {
        switch code {
        case -1: return "The kernel isn't ready on this device."
        case -2: return "Couldn't find SpringBoard."
        case -3: return "Couldn't open a session to SpringBoard. Try again."
        default: return "Couldn't open a SpringBoard session (code \(code))."
        }
    }

    // Tester-facing (English): why the aura renderer refused to draw.
    nonisolated private static func auraApplyMessage(_ code: Int32) -> String {
        switch code {
        case -100: return "No SpringBoard session was open."
        case -4: return "The SpringBoard session wasn't ready to render."
        case -5: return "This iOS version isn't supported by the aura renderer yet."
        case -23: return "The SpringBoard session wasn't healthy."
        case -2, -22: return "Internal effect-flags error."
        case -3: return "Effect / surface mismatch."
        default: return "Couldn't draw the aura (code \(code))."
        }
    }

    func run() {
        guard !running,
              ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 else { return }
        let manager = EagleAccessManager.shared
        guard !manager.dsready, !manager.dsrunning else {
            failure = "La sesión de Prepare está activa. La prueba aislada requiere una sesión nueva de la app."
            return
        }
        // La tarjeta aislada tambien reserva el acceso nativo: no puede correr
        // en paralelo con Prepare ni cerrar la sesion que Prepare conserva.
        let nativeLease = eagle_rc_lease_try_prepare(nil)
        guard nativeLease != 0 else {
            failure = "El acceso nativo está ocupado; espera a que termine la operación actual."
            return
        }
        guard eagle_rc_lease_old_closed(nativeLease) else {
            eagle_rc_lease_abort_prepare(nativeLease)
            failure = "Hay otra sesión nativa activa; no se inició la prueba de lara."
            return
        }
        running = true
        verified = false
        failure = nil
        kernelBase = 0
        prepareVerified = false
        prepareFailure = nil
        backgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "Lara kernel check"
        ) { [weak self] in
            // Best-effort: if background time expires the engine still tears
            // itself down inside the work block below.
            _ = self
        }

        DispatchQueue.global(qos: .userInitiated).async {
            // Download and cache this device's signed offsets profile first,
            // exactly like the lara app does at startup. Without the matching
            // profile, lk_init() cannot resolve kernel offsets for this build.
            let workerBound = eagle_rc_lease_bind_worker(nativeLease)
            let profileOK = workerBound && LKProfileUpdater.shared.ensureProfileForStartup()
            let initStatus = profileOK ? lk_init() : -1
            var ok = false
            var base: UInt64 = 0
            var err: String?
            var prepOK = false
            var prepErr: String?
            if !workerBound {
                err = "No se pudo reservar el acceso nativo para la prueba de lara."
            } else if initStatus != 0 {
                err = "lara init devolvió \(initStatus): no se logró acceso al kernel en este dispositivo o falta su perfil de offsets."
            } else {
                base = lk_kbase_get()
                let proof = lk_selftest()
                if proof == 0 {
                    ok = true
                    // Kernel R/W confirmed — now exercise the VFS + sandbox
                    // primitives Prepare needs (Stage 2a), still without wiring
                    // any Eagle feature.
                    let prep = lk_prepare_selftest()
                    if prep == 0 {
                        prepOK = true
                    } else {
                        prepErr = "VFS/sandbox falló en la etapa «\(Self.prepareStageName(prep))» (código \(prep))."
                    }
                } else {
                    err = "La prueba de lectura/escritura devolvió \(proof)."
                }
            }
            if workerBound {
                lk_fini()
                eagle_rc_lease_unbind_worker(nativeLease)
                if !eagle_rc_lease_finish_prepare(nativeLease) {
                    eagle_rc_lease_quarantine()
                    ok = false
                    prepOK = false
                    err = "La prueba terminó, pero no se pudo verificar el cierre de su reserva nativa. Reinicia Eagle."
                }
            } else {
                eagle_rc_lease_abort_prepare(nativeLease)
            }

            DispatchQueue.main.async {
                if self.backgroundTask != .invalid {
                    UIApplication.shared.endBackgroundTask(self.backgroundTask)
                    self.backgroundTask = .invalid
                }
                self.running = false
                self.verified = ok
                self.kernelBase = ok ? base : 0
                self.failure = err
                self.prepareVerified = prepOK
                self.prepareFailure = prepErr
                if ok {
                    globallogger.log(String(format:
                        "(lara) kernel read/write verified; base 0x%llx", base))
                    if prepOK {
                        globallogger.log("(lara) VFS + sandbox verified")
                    } else if let prepErr {
                        globallogger.log("(lara) prepare check failed: \(prepErr)")
                    }
                } else if let err {
                    globallogger.log("(lara) kernel check failed: \(err)")
                }
            }
        }
    }

    /// Prueba aislada y opcional del motor RemoteCall de lara: entra en un
    /// proceso del sistema, le llama getpid() de forma remota y comprueba que el
    /// número coincida. Es la capacidad que los efectos visuales (Dock, Island,
    /// Aura, Live Icons) necesitan. Más delicada que la de kernel/VFS; por eso
    /// tiene su propio botón y no habilita ningún efecto.
    func runRemoteCall() {
        guard !running,
              ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 else { return }
        let manager = EagleAccessManager.shared
        guard !manager.dsready, !manager.dsrunning else {
            remoteCallFailure = "La sesión de Prepare está activa. La prueba aislada requiere una sesión nueva de la app."
            return
        }
        let nativeLease = eagle_rc_lease_try_prepare(nil)
        guard nativeLease != 0 else {
            remoteCallFailure = "El acceso nativo está ocupado; espera a que termine la operación actual."
            return
        }
        guard eagle_rc_lease_old_closed(nativeLease) else {
            eagle_rc_lease_abort_prepare(nativeLease)
            remoteCallFailure = "Hay otra sesión nativa activa; no se inició la prueba de lara."
            return
        }
        running = true
        remoteCallVerified = false
        remoteCallFailure = nil
        backgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "Lara RemoteCall check"
        ) { [weak self] in
            _ = self
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let workerBound = eagle_rc_lease_bind_worker(nativeLease)
            let profileOK = workerBound && LKProfileUpdater.shared.ensureProfileForStartup()
            let initStatus = profileOK ? lk_init() : -1
            var ok = false
            var err: String?
            if !workerBound {
                err = "No se pudo reservar el acceso nativo para la prueba de lara."
            } else if initStatus != 0 {
                err = "lara init devolvió \(initStatus): no se logró acceso al kernel en este dispositivo o falta su perfil de offsets."
            } else {
                let rc = lk_rc_selftest()
                if rc == 0 {
                    ok = true
                } else {
                    err = "RemoteCall falló en la etapa «\(Self.remoteCallStageName(rc))» (código \(rc))."
                }
            }
            if workerBound {
                lk_fini()
                eagle_rc_lease_unbind_worker(nativeLease)
                if !eagle_rc_lease_finish_prepare(nativeLease) {
                    eagle_rc_lease_quarantine()
                    ok = false
                    err = "La prueba terminó, pero no se pudo verificar el cierre de su reserva nativa. Reinicia Eagle."
                }
            } else {
                eagle_rc_lease_abort_prepare(nativeLease)
            }

            DispatchQueue.main.async {
                if self.backgroundTask != .invalid {
                    UIApplication.shared.endBackgroundTask(self.backgroundTask)
                    self.backgroundTask = .invalid
                }
                self.running = false
                self.remoteCallVerified = ok
                self.remoteCallFailure = err
                if ok {
                    globallogger.log("(lara) RemoteCall verified: ObjC call inside SpringBoard succeeded")
                } else if let err {
                    globallogger.log("(lara) RemoteCall check failed: \(err)")
                }
            }
        }
    }

    /// The tester's own-eyes verdict on whether the aura showed. This, not the
    /// renderer's return code, is the real result of the visual test.
    func confirmAura(_ saw: Bool) {
        auraConfirmed = saw
        globallogger.log("(lara) aura visual confirm: \(saw ? "SEEN on screen" : "not seen")")
    }

    /// First REAL visual effect over lara: open a session to SpringBoard and
    /// paint a red glow on the Dynamic Island, then hold it on screen a few
    /// seconds so the tester can see it. Same isolated scaffold as the other
    /// lara tests (fresh app session, native lease, kernel up then down); it does
    /// NOT go through the normal Aura Studio UI and enables nothing permanent.
    func runAura() {
        guard !running,
              ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 else { return }
        let manager = EagleAccessManager.shared
        guard !manager.dsready, !manager.dsrunning else {
            auraFailure = "A Prepare session is active. The isolated test needs a fresh app session."
            return
        }
        let nativeLease = eagle_rc_lease_try_prepare(nil)
        guard nativeLease != 0 else {
            auraFailure = "Native access is busy; wait for the current operation to finish."
            return
        }
        guard eagle_rc_lease_old_closed(nativeLease) else {
            eagle_rc_lease_abort_prepare(nativeLease)
            auraFailure = "Another native session is active; the aura test did not start."
            return
        }
        running = true
        auraApplied = false
        auraConfirmed = nil
        auraFailure = nil
        backgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "Lara aura test"
        ) { [weak self] in
            _ = self
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let workerBound = eagle_rc_lease_bind_worker(nativeLease)
            let profileOK = workerBound && LKProfileUpdater.shared.ensureProfileForStartup()
            let initStatus = profileOK ? lk_init() : -1
            var applied = false
            var err: String?
            var code: Int32 = 0
            if !workerBound {
                err = "Couldn't reserve native access for the aura test."
            } else if initStatus != 0 {
                err = "lara init returned \(initStatus): no kernel access on this device or its offsets profile is missing."
            } else {
                let open = lk_sb_open()
                if open != 0 {
                    code = open
                    err = Self.auraOpenMessage(open)
                } else {
                    // Dynamic Island, glow mode, bright red: surface 1, flags 1
                    // (EagleAuraStudioIsland), mode 1 (glow), rgb 255,0,0.
                    let r = lk_sb_apply_aura(1, 0, 0, 100, 255, 0, 0, 1, 1)
                    code = r
                    // On success the renderer returns the BITMASK of the
                    // surfaces it painted (EagleAuraStudioIsland == 1), never 0.
                    // Bit 30 (MotionDegraded) may also be set and still counts
                    // as painted. Only a negative value is a real error.
                    let islandBit: Int32 = 1          // EagleAuraStudioIsland
                    if r > 0 && (r & islandBit) != 0 {
                        applied = true
                        // Hold the glow on screen so the tester can look at it.
                        Thread.sleep(forTimeInterval: 5)
                    } else {
                        err = Self.auraApplyMessage(r)
                    }
                    lk_sb_close()
                }
            }
            if workerBound {
                lk_fini()
                eagle_rc_lease_unbind_worker(nativeLease)
                if !eagle_rc_lease_finish_prepare(nativeLease) {
                    eagle_rc_lease_quarantine()
                    applied = false
                    err = "The test finished, but its native reservation couldn't be confirmed closed. Restart Eagle."
                }
            } else {
                eagle_rc_lease_abort_prepare(nativeLease)
            }

            DispatchQueue.main.async {
                if self.backgroundTask != .invalid {
                    UIApplication.shared.endBackgroundTask(self.backgroundTask)
                    self.backgroundTask = .invalid
                }
                self.running = false
                self.auraApplied = applied
                self.auraFailure = err
                if applied {
                    globallogger.log("(lara) aura applied to Dynamic Island (renderer flags \(code)); awaiting visual confirm")
                } else if let err {
                    globallogger.log("(lara) aura test failed: \(err) [code \(code)]")
                }
            }
        }
    }
}
