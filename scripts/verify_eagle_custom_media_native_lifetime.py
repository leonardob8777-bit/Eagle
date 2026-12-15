#!/usr/bin/env python3
"""Keep a real temporary frame package alive through the native wait boundary."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]
for surface in ('Island', 'Dock'):
    source = (root / app_source_path(f'EagleAdapters/Access/Eagle{surface}GalleryExecutor.swift')).read_text()
    start = source.index(f'let response: {surface}GalleryNativeResponse = await withCheckedContinuation')
    end = source.index('guard response.targetPID == response.springBoardPID', start)
    native_wait = source[start:end]
    dispatch = ('let workItem = DispatchWorkItem {' if surface == 'Island'
                else 'DispatchQueue.global(qos: .userInitiated).async {')
    lease = 'defer { withExtendedLifetime(custom) {} }'
    assert (dispatch in native_wait and lease in native_wait and
            native_wait.index(dispatch) < native_wait.index(lease) <
            native_wait.index('eagle_set_aura_studio(') <
            native_wait.index('continuation.resume(')), \
        f'RED: {surface} can release its custom frame package before native read completes'

fixture = r'''
import Foundation

final class NativeGate: @unchecked Sendable {
    let preparing = DispatchSemaphore(value: 0)
    let beginNative = DispatchSemaphore(value: 0)
    let started = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
}

final class Owner: @unchecked Sendable {
    private let lock = NSLock()
    private var package: EagleCustomMediaFramePackage?
    init(_ package: EagleCustomMediaFramePackage) { self.package = package }
    func take() -> EagleCustomMediaFramePackage {
        lock.lock(); defer { lock.unlock() }
        let result = package!
        package = nil
        return result
    }
}

func nativeWait(custom: EagleCustomMediaFramePackage, gate: NativeGate) async -> Bool {
    let frame = custom.directory.appendingPathComponent("frame01.png").path
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            gate.preparing.signal()
            gate.beginNative.wait()
            continuation.resume()
        }
    }
    return await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            defer { withExtendedLifetime(custom) {} }
            gate.started.signal()
            gate.resume.wait()
            continuation.resume(returning: FileManager.default.fileExists(atPath: frame))
        }
    }
}

@main enum Checks {
    static func main() async throws {
        for surface in ["Island", "Dock"] {
            let base = FileManager.default.temporaryDirectory.appendingPathComponent(
                "eagle-native-lease-\(surface)-\(UUID().uuidString)", isDirectory: true
            )
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: base) }
            let directory = EagleCustomMediaFrameDrafts.newDirectory(in: base)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let frame = directory.appendingPathComponent("frame01.png")
            try Data([1, 2, 3]).write(to: frame)
            let owner: Owner = {
                let package = EagleCustomMediaFramePackage(
                    directory: directory, frameCount: 1, duration: 1,
                    identity: EagleCustomMediaFrameDirectoryIdentity(directory)!,
                    frames: [EagleCustomMediaFrameFileIdentity(at: frame)!]
                )
                return Owner(package)
            }()
            let gate = NativeGate()
            let task = Task.detached { await nativeWait(custom: owner.take(), gate: gate) }
            precondition(gate.preparing.wait(timeout: .now() + 3) == .success,
                         "\(surface): remote preparation did not start")
            precondition(FileManager.default.fileExists(atPath: frame.path),
                         "\(surface): remote preparation lost its temporary frame")
            gate.beginNative.signal()
            precondition(gate.started.wait(timeout: .now() + 3) == .success,
                         "\(surface): native call did not start")
            precondition(FileManager.default.fileExists(atPath: frame.path),
                         "\(surface): native call lost its temporary frame before read")
            gate.resume.signal()
            let readable = await task.value
            precondition(readable, "\(surface): native call could not read frame")
            // The package owns cleanup. The test does not remove the frame.
            for _ in 0..<50 where FileManager.default.fileExists(atPath: frame.path) {
                try await Task.sleep(for: .milliseconds(10))
            }
            precondition(!FileManager.default.fileExists(atPath: frame.path),
                         "\(surface): package cleanup did not follow native completion")
        }
        print("PASS: real Island/Dock frame package survives a paused native call and cleans after response")
    }
}
'''

with tempfile.TemporaryDirectory(prefix='eagle-native-media-lease-') as scratch:
    file = Path(scratch) / 'Check.swift'
    binary = Path(scratch) / 'check'
    file.write_text(fixture)
    subprocess.run([
        'swiftc', '-O', '-parse-as-library', '-swift-version', '6',
        'EagleSources/EagleCore/Media/EagleCustomMediaModels.swift',
        'EagleSources/EagleCore/Networking/EagleBoundedDownloadedData.swift',
        'EagleSources/EagleAdapters/Media/EagleCustomMediaFramePackage.swift',
        str(file), '-o', str(binary)
    ], cwd=root, check=True, timeout=90)
    subprocess.run([str(binary)], cwd=root, check=True, timeout=30)
