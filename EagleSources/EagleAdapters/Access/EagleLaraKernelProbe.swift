import Combine
import Foundation
import UIKit

/// Isolated kernel read/write check backed by the sealed lara (libkrw) engine
/// (see EagleSources/LaraKRW/lk_shim.h). It is deliberately separate from
/// DarkSword and Terminus: passing it does NOT enable Prepare, Dock, Island,
/// Aura or file features — it only proves the lara engine can read/write kernel
/// memory on this exact device and then closes its session.
@MainActor
final class EagleLaraKernelProbe: ObservableObject {
    static let shared = EagleLaraKernelProbe()

    @Published private(set) var running = false
    @Published private(set) var verified = false
    @Published private(set) var failure: String?
    @Published private(set) var kernelBase: UInt64 = 0

    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    func run() {
        guard !running,
              ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 else { return }
        running = true
        verified = false
        failure = nil
        kernelBase = 0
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
            _ = LKProfileUpdater.shared.ensureProfileForStartup()
            let initStatus = lk_init()
            var ok = false
            var base: UInt64 = 0
            var err: String?
            if initStatus != 0 {
                err = "lara init devolvió \(initStatus): no se logró acceso al kernel en este dispositivo o falta su perfil de offsets."
            } else {
                base = lk_kbase_get()
                let proof = lk_selftest()
                if proof == 0 {
                    ok = true
                } else {
                    err = "La prueba de lectura/escritura devolvió \(proof)."
                }
            }
            lk_fini()

            DispatchQueue.main.async {
                if self.backgroundTask != .invalid {
                    UIApplication.shared.endBackgroundTask(self.backgroundTask)
                    self.backgroundTask = .invalid
                }
                self.running = false
                self.verified = ok
                self.kernelBase = ok ? base : 0
                self.failure = err
                if ok {
                    globallogger.log(String(format:
                        "(lara) kernel read/write verified; base 0x%llx", base))
                } else if let err {
                    globallogger.log("(lara) kernel check failed: \(err)")
                }
            }
        }
    }
}
