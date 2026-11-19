import Combine
import Foundation

/// Current preparation state and native app-decrypt operations used by the view.
final class EagleAppDecryptAccess: ObservableObject {
    let objectWillChange: ObservableObjectPublisher
    private let sandboxReady: () -> Bool
    private let engineReady: () -> Bool
    private let log: (String) -> Void
    private let installLogCallback: () -> Void
    private let processID: (String) -> pid_t
    private let encryptionStatus: (String, String) -> Int32
    private let pathEncryptionStatus: (String) -> Int32
    private let launchApplication: (String) -> Int32
    private let decryptBinary: (String, pid_t, String) -> Int32

    var isSandboxReady: Bool { sandboxReady() }
    var isEngineReady: Bool { engineReady() }

    init(
        objectWillChange: ObservableObjectPublisher,
        sandboxReady: @escaping () -> Bool,
        engineReady: @escaping () -> Bool,
        log: @escaping (String) -> Void,
        installLogCallback: @escaping () -> Void,
        processID: @escaping (String) -> pid_t,
        encryptionStatus: @escaping (String, String) -> Int32,
        pathEncryptionStatus: @escaping (String) -> Int32,
        launchApplication: @escaping (String) -> Int32,
        decryptBinary: @escaping (String, pid_t, String) -> Int32
    ) {
        self.objectWillChange = objectWillChange
        self.sandboxReady = sandboxReady
        self.engineReady = engineReady
        self.log = log
        self.installLogCallback = installLogCallback
        self.processID = processID
        self.encryptionStatus = encryptionStatus
        self.pathEncryptionStatus = pathEncryptionStatus
        self.launchApplication = launchApplication
        self.decryptBinary = decryptBinary
    }

    func startLogging() { installLogCallback() }
    func record(_ message: String) { log(message) }
    func pid(for executable: String) -> pid_t { processID(executable) }
    func encryption(of bundlePath: String, executable: String) -> Int32 {
        encryptionStatus(bundlePath, executable)
    }
    func encryption(of binaryPath: String) -> Int32 { pathEncryptionStatus(binaryPath) }
    func launch(_ bundleID: String) -> Int32 { launchApplication(bundleID) }
    func decrypt(_ binaryPath: String, pid: pid_t, to outputPath: String) -> Int32 {
        decryptBinary(binaryPath, pid, outputPath)
    }

    static func legacy(manager: EagleAccessManager) -> EagleAppDecryptAccess {
        EagleAppDecryptAccess(
            objectWillChange: manager.objectWillChange,
            sandboxReady: { manager.sbxready },
            engineReady: { manager.dsready },
            log: { manager.logmsg($0) },
            installLogCallback: {
                set_log_callback { message in
                    guard let message else { return }
                    let text = String(cString: message)
                    DispatchQueue.main.async {
                        EagleAccessManager.shared.logmsg("(decrypt) \(text)")
                    }
                }
            },
            processID: { find_process_pid($0) },
            encryptionStatus: { is_encrypted($0, $1) },
            pathEncryptionStatus: { is_encrypted_path($0) },
            launchApplication: { launch_app($0) },
            decryptBinary: { decrypt_binary_pid($0, $1, $2) }
        )
    }
}
