#!/usr/bin/env python3
"""Exercise the fail-closed Terminus VFS contract with synthetic backends."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


FIXTURE = r'''
import Foundation

nonisolated final class FakeBackend: EagleTerminusVFSBackend, @unchecked Sendable {
    let profile: EagleTerminusProfile
    var current = true
    var incompleteProof = false
    var wrongGeneration = false
    var onBegin: (() -> Void)?
    var onRead: (() -> Void)?
    var reads = 0
    var writes = 0
    var leases = 0

    init(profile: EagleTerminusProfile) { self.profile = profile }

    func establish(
        context: EagleAccessContext,
        kernel: EagleTerminusVFSKernelSnapshot
    ) -> Result<EagleTerminusVFSNativeProof, EagleTerminusVFSFailure> {
        .success(EagleTerminusVFSNativeProof(
            machine: context.machine,
            systemBuild: context.systemBuild ?? "",
            generation: wrongGeneration ? UUID() : kernel.generation,
            kernelBase: kernel.kernelBase,
            selfProc: 0xfffffe0000001000,
            selfTask: 0xfffffe0000002000,
            rootVnode: 0xfffffe0000003000,
            procTaskLayoutVerified: true,
            vnodeNamecacheLayoutVerified: true,
            vmMapLayoutVerified: true,
            exactFileReadVerified: true,
            exactFileWriteRestoreVerified: !incompleteProof
        ))
    }

    func sessionIsCurrent(generation: UUID) -> Bool { current }
    func beginOperation(generation: UUID) -> Bool {
        guard current else { return false }
        leases += 1
        onBegin?()
        return true
    }
    func endOperation(generation: UUID) { leases -= 1 }
    func listDirectory(path: String) -> EagleVFSListResult {
        reads += 1
        return .listed([EagleVFSDirectoryEntry(name: "item", isDirectory: false)])
    }
    func readFile(path: String, maxSize: Int) -> Data? {
        reads += 1
        onRead?()
        return Data([1, 2, 3])
    }
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? {
        reads += 1
        return Data([4, 5])
    }
    func fileSize(path: String) -> Int64 { reads += 1; return 3 }
    func writeFile(path: String, data: Data) -> Bool { writes += 1; return true }
    func overwriteFile(target: String, source: String) -> Int32 {
        writes += 1
        return 0
    }
    func zeroFile(path: String, entireFile: Bool) -> Int32 {
        writes += 1
        return 0
    }
}

func context(_ machine: String, _ build: String) -> EagleAccessContext {
    EagleAccessContext(
        version: OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0),
        machine: machine, systemBuild: build
    )
}

func failed(_ result: Result<Void, EagleTerminusVFSFailure>,
            _ expected: EagleTerminusVFSFailure) -> Bool {
    if case .failure(let actual) = result { return actual == expected }
    return false
}

func succeeded(_ result: Result<Void, EagleTerminusVFSFailure>) -> Bool {
    if case .success = result { return true }
    return false
}

let capable = EagleTerminusVFSKernelSnapshot(
    generation: UUID(), capabilities: (1 << 5) | (1 << 6),
    kernelBase: 0xfffffe000700c000, kernelSlide: 0x4000,
    mappedIOVerified: true
)
let target = context("iPhone19,2", "24A446")
let nilBackend = EagleTerminusVFSBoundary()
precondition(failed(nilBackend.initialize(context: target, kernel: capable),
    .backendUnavailable))
precondition(!nilBackend.isReady)
precondition(nilBackend.lastFailure == .backendUnavailable)
precondition(nilBackend.readFile(path: "/var/mobile/test", maxSize: 10) == nil)
precondition(!nilBackend.writeFile(path: "/var/mobile/test", data: Data([1])))
precondition(nilBackend.overwriteFile(target: "/var/mobile/test", source: "/tmp/src") == -1)

let backend = FakeBackend(profile: .iPhone19_2_24A446)
let boundary = EagleTerminusVFSBoundary(backend: backend)
precondition(failed(boundary.initialize(context: context("iPhone19,4", "24C65"), kernel: capable),
    .profileHasNoMappedKRW))
precondition(failed(boundary.initialize(context: context("iPhone19,2", "wrong"), kernel: capable),
    .noExactProfile))
precondition(failed(boundary.initialize(context: target, kernel: EagleTerminusVFSKernelSnapshot(
    generation: UUID(), capabilities: 1 << 6,
    kernelBase: capable.kernelBase, kernelSlide: capable.kernelSlide,
    mappedIOVerified: true
)), .mappedReadUnavailable))
precondition(failed(boundary.initialize(context: target, kernel: EagleTerminusVFSKernelSnapshot(
    generation: UUID(), capabilities: 1 << 5,
    kernelBase: capable.kernelBase, kernelSlide: capable.kernelSlide,
    mappedIOVerified: true
)), .mappedWriteUnavailable))
precondition(failed(boundary.initialize(context: target, kernel: EagleTerminusVFSKernelSnapshot(
    generation: UUID(), capabilities: capable.capabilities,
    kernelBase: 0, kernelSlide: capable.kernelSlide,
    mappedIOVerified: true
)), .kernelSessionUnverified))
precondition(failed(boundary.initialize(context: target, kernel: EagleTerminusVFSKernelSnapshot(
    generation: UUID(), capabilities: capable.capabilities,
    kernelBase: capable.kernelBase, kernelSlide: capable.kernelSlide,
    mappedIOVerified: false
)), .kernelSessionUnverified))

backend.incompleteProof = true
precondition(failed(boundary.initialize(context: target, kernel: capable),
    .invalidNativeProof))
precondition(!boundary.isReady)
backend.incompleteProof = false
backend.wrongGeneration = true
precondition(failed(boundary.initialize(context: target, kernel: capable),
    .invalidNativeProof))
backend.wrongGeneration = false

precondition(succeeded(boundary.initialize(context: target, kernel: capable)))
precondition(boundary.isReady)
precondition(boundary.lastFailure == nil)
let zeroSlide = EagleTerminusVFSKernelSnapshot(
    generation: capable.generation, capabilities: capable.capabilities,
    kernelBase: capable.kernelBase, kernelSlide: 0,
    mappedIOVerified: true
)
precondition(succeeded(boundary.initialize(context: target, kernel: zeroSlide)))
precondition(boundary.isReady)
precondition(boundary.readFile(path: "/var/mobile/test", maxSize: 2) == nil)
precondition(boundary.readFile(path: "/var/mobile/test", maxSize: 3) == Data([1, 2, 3]))
precondition(boundary.readFileChunk(path: "/var/mobile/test", count: 2, offset: 0) == Data([4, 5]))
precondition(boundary.fileSize(path: "/var/mobile/test") == 3)
precondition(boundary.writeFile(path: "/var/mobile/test", data: Data([1])))
precondition(backend.writes == 1)
precondition(backend.leases == 0)

backend.onRead = { boundary.invalidate() }
precondition(boundary.readFile(path: "/var/mobile/test", maxSize: 3) == nil)
precondition(backend.leases == 0)
precondition(!boundary.isReady)
backend.onRead = nil
precondition(succeeded(boundary.initialize(context: target, kernel: capable)))
backend.onBegin = { boundary.invalidate() }
let priorWrites = backend.writes
precondition(!boundary.writeFile(path: "/var/mobile/test", data: Data([1])))
precondition(backend.writes == priorWrites)
precondition(backend.leases == 0)
backend.onBegin = nil
precondition(succeeded(boundary.initialize(context: target, kernel: capable)))

backend.current = false
precondition(!boundary.isReady)
precondition(boundary.lastFailure == .kernelSessionUnverified)
precondition(boundary.readFile(path: "/var/mobile/test", maxSize: 3) == nil)
precondition(!boundary.writeFile(path: "/var/mobile/test", data: Data([1])))
precondition(backend.writes == 1)
boundary.invalidate()
precondition(!boundary.isReady)
print("PASS: Terminus VFS stays closed without exact layout and file proof")
'''


def main() -> None:
    repo = Path(__file__).resolve().parents[1]
    sources = [
        "EagleCore/Access/EagleAccessRoute.swift",
        "EagleCore/Access/EagleTerminusProfile.swift",
        "EagleCore/Access/EagleVFSReadAccess.swift",
        "EagleCore/Access/EagleVFSWriteAccess.swift",
        "EagleAdapters/Access/EagleTerminusVFSBoundary.swift",
    ]
    with tempfile.TemporaryDirectory(prefix="eagle-terminus-vfs-") as directory:
        source = Path(directory) / "main.swift"
        executable = Path(directory) / "checks"
        source.write_text(FIXTURE)
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-strict-concurrency=complete", "-warnings-as-errors",
            *(str(repo / app_source_path(path)) for path in sources),
            str(source), "-o", str(executable),
        ], check=True, timeout=60)
        subprocess.run([str(executable)], check=True, timeout=30)


if __name__ == "__main__":
    main()
