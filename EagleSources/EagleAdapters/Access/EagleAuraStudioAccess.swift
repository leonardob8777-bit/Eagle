import Foundation

@MainActor
struct EagleAuraStudioAccess {
    nonisolated struct Session: @unchecked Sendable {
        fileprivate enum Backend {
            case darkSword(RemoteCall)
            case lara(any EagleSpringBoardAuraAccess, pid: Int32)
        }
        fileprivate let backend: Backend

        var pid: Int32 {
            switch backend {
            case .darkSword(let process): return process.pid
            case .lara(_, let pid): return pid
            }
        }
        var creatingExtraThread: Bool {
            switch backend {
            case .darkSword(let process): return process.creatingExtraThread
            // lara's session readiness is proven by Prepare + its own self-test.
            case .lara: return true
            }
        }
        var lastError: String? {
            switch backend {
            case .darkSword(let process): return process.lastError
            case .lara: return nil
            }
        }
        var isHealthy: Bool {
            switch backend {
            case .darkSword(let process): return process.isHealthy
            case .lara: return true
            }
        }
        var lastCallTimedOut: Bool {
            switch backend {
            case .darkSword(let process): return process.lastCallTimedOut
            case .lara: return false
            }
        }

        // The caller retains its existing exclusive operation and worker queue.
        func apply(
            operation: EagleAuraStudioOperation,
            step: EagleAuraStudioOperationStep,
            position: EagleGalleryPosition,
            positionSurface: Int32,
            red: Int32,
            green: Int32,
            blue: Int32,
            shadowPercent: Int32 = 100
        ) -> Int32 {
            switch backend {
            case .darkSword(let process):
                return autoreleasepool {
                    eagle_configure_gallery_position(positionSurface, position.x, position.y)
                    defer { eagle_configure_gallery_position(positionSurface, 0, 0) }
                    eagle_configure_aura_shadow_intensity(positionSurface, shadowPercent)
                    defer { eagle_configure_aura_shadow_intensity(positionSurface, 100) }
                    return eagle_set_aura_studio(
                        process, red, green, blue, Int32(operation.nativeMode), step.flag
                    )
                }
            case .lara(let aura, _):
                // Same sealed renderer, same contract: returns the painted-surface
                // bitmask (Island == 1) on success, negative on error. Position
                // and shadow are configured and reset inside lk_sb_apply_aura.
                return aura.applySpringBoardAura(
                    surface: positionSurface,
                    x: Double(position.x),
                    y: Double(position.y),
                    shadowPercent: shadowPercent,
                    red: red,
                    green: green,
                    blue: blue,
                    mode: Int32(operation.nativeMode),
                    flags: step.flag
                )
            }
        }
    }

    let manager: EagleAccessManager

    nonisolated static func currentSpringBoardPID(waitUntilAvailable: Bool = false) -> Int32 {
        // DarkSword's find_process_pid reads the pid through DarkSword kernel
        // primitives that are inert under lara, so it returns -1 there and the
        // Aura session identity check (target > 0) fails. When lara's kernel is
        // up, read the pid through it; otherwise fall back to DarkSword's lookup.
        if lk_access_ready() {
            // A failed/busy lara lookup must not enter a different engine.
            return EagleLaraPrepareEngine.currentSpringBoardPID(
                waitUntilAvailable: waitUntilAvailable
            )
        }
        return "SpringBoard".withCString { find_process_pid($0) }
    }

    func prepareFreshSession(completion: @escaping (Session?, String?) -> Void) {
        // lara paints through its own kernel transport (no RemoteCall). When the
        // prepared engine supplies that path, hand back a lara-backed session at
        // once; otherwise build a fresh DarkSword RemoteCall exactly as before.
        if let aura = manager.preparedSpringBoardAuraAccess {
            let pid = Self.currentSpringBoardPID()
            guard pid != EagleSpringBoardProcessIdentity.busyPID else {
                completion(nil, "A native operation is still running. Please wait.")
                return
            }
            completion(Session(backend: .lara(aura, pid: pid)), nil)
            return
        }
        manager.prepareFreshRemoteCall(process: "SpringBoard", timeout: 20) { process, error in
            completion(process.map { Session(backend: .darkSword($0)) }, error)
        }
    }

    func beginExclusive(label: String, session: Session) -> Bool {
        switch session.backend {
        case .darkSword(let process):
            return manager.beginExclusiveRemoteCall(label: label, expectedSession: process)
        case .lara:
            // lara serializes each apply through its own native-operation lease
            // and VFS gate (inside applySpringBoardAura); there is no separate
            // RemoteCall session to reserve here.
            return true
        }
    }

    func endExclusive(label: String) {
        manager.endExclusiveRemoteCall(label: label)
    }

    func quarantine(reason: String) {
        manager.quarantineRemoteCall(reason: reason)
    }
}
