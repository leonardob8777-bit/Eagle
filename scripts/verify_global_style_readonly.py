#!/usr/bin/env python3
"""Exercise actual filtered preference-reader code with inert file/provider fakes.

The production reader, parser, factory and shared Island document helper are
extracted unchanged. Real Sendable snapshot/reservation code owns the fake
generation. No host preference file, renderer, engine or device is accessed.
"""
from pathlib import Path
import argparse
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]


def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    cursor, depth = source.index("{", start) + 1, 1
    while depth:
        assert cursor < len(source), marker
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


def verify(out: Path) -> None:
    src = ROOT / "EagleSources"
    service = (src / "EagleServices/Preferences/EagleMobileGestaltAccess.swift").read_text()
    members = [
        "    nonisolated enum IslandDocument:",
        "    nonisolated enum GlobalStyleKey:",
        "    nonisolated enum GlobalStyleValue:",
        "    nonisolated enum GlobalStyleDomain:",
        "    nonisolated enum GlobalStyleDocument:",
        "    nonisolated struct GlobalStyleReading:",
        "    nonisolated struct GlobalStyleReport:",
        "    nonisolated struct GlobalStyleReader:",
        "    static func makeGlobalStyleReader(",
        "    private nonisolated static func readIslandDocument(",
    ]
    reader = declaration(service, members[7])
    helper = declaration(service, members[-1])
    factory = declaration(service, members[-2])
    assert "snapshot.withCurrentNativeSession(" in reader and "autoreleasepool {" in reader
    assert "snapshot.readFile(" not in helper and "snapshot.listDirectory(" not in helper
    assert "snapshot.engine.readFile(" in helper and "snapshot.engine.listDirectory(" in helper
    assert not any(call in factory for call in ("readFile(", "fileSize(", "listDirectory(", "Data(", "begin("))
    assert not any(call in reader + helper for call in ("overwrite(", "write(", "respring(", "makeIslandSession("))
    plist = (src / "EagleServices/Preferences/EaglePropertyListService.swift").read_text()
    maximum = re.search(r"static let maximumDocumentBytes = ([^\n]+)", plist).group(1)
    code = PREFIX.replace("MAXIMUM", maximum)
    code += "\n@MainActor struct EagleMobileGestaltAccess {\n"
    code += "\n".join(declaration(service, marker) for marker in members)
    code += "\n}\n" + CHECKS
    out.mkdir(parents=True, exist_ok=True)
    fixture = out / "FilteredReads.swift"
    fixture.write_text(code)
    sources = [
        "EagleCore/Access/EagleVFSReadAccess.swift",
        "EagleCore/Files/EagleFileBrowserReadReservation.swift",
        "EagleServices/Files/EagleFileBrowserReadWorker.swift",
    ]
    for name, flags in (("debug", ["-Onone"]), ("release", ["-O"])):
        binary = out / name
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
            "-warnings-as-errors", "-parse-as-library", *flags,
            *[str(src / path) for path in sources], str(fixture), "-o", str(binary),
        ], check=True, timeout=60)
        subprocess.run([str(binary)], check=True, timeout=30)


PREFIX = r'''
import Foundation
import CoreFoundation
nonisolated enum EaglePropertyListService { static let maximumDocumentBytes = MAXIMUM }
let managed = "/var/Managed Preferences/mobile/.GlobalPreferences.plist"
let standard = "/private/var/mobile/Library/Preferences/.GlobalPreferences.plist"
nonisolated final class State: @unchecked Sendable {
    // Tests change inputs before a detached read and inspect only after await.
    // No two test tasks access this mutable fixture state simultaneously.
    var data: [String: Data] = [:]
    var unreadable: Set<String> = []
    var declaredSize: [String: Int64] = [:]
    var presentNames: Set<String> = []
    var localExisting: Set<String> = []
    var localParentEmpty = false, failedListing = false, changingSize = false
    var sizeCalls: [String: Int] = [:]
    var active = 0, begins = 0, ends = 0, snapshots = 0, reads = 0
    var generation: UInt64 = 1, allowBegin = true
    var events: [String] = []
    func io(_ kind: String, _ path: String) {
        precondition(!Thread.isMainThread && active == 1)
        if kind == "list" {
            precondition([URL(fileURLWithPath: managed).deletingLastPathComponent().path,
                          URL(fileURLWithPath: standard).deletingLastPathComponent().path].contains(path))
        } else { precondition([managed, standard].contains(path)) }
        events.append(kind)
    }
}
nonisolated final class FakeFiles: @unchecked Sendable {
    let state: State
    init(_ state: State) { self.state = state }
    func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        state.io("local-stat", path)
        guard state.localExisting.contains(path) else { throw CocoaError(.fileReadNoSuchFile) }
        // Positive zero-length metadata exercises existing-but-unreadable
        // without ever reaching Foundation Data(contentsOf:).
        return [.size: NSNumber(value: 0)]
    }
    func contentsOfDirectory(atPath path: String) throws -> [String] {
        state.io("list", path)
        if state.localParentEmpty { return [] }
        throw CocoaError(.fileReadNoPermission)
    }
}
// Intercepts only the extracted helper's Foundation metadata calls. The fake
// never provides positive readable attributes, so no host Data file read runs.
nonisolated enum FileManager {
    nonisolated(unsafe) static var `default` = FakeFiles(State())
}
nonisolated final class Engine: EagleVFSReadAccess, @unchecked Sendable {
    let state: State
    init(_ state: State) { self.state = state }
    func fileSize(path: String) -> Int64 {
        state.io("size", path); state.sizeCalls[path, default: 0] += 1
        let size = state.declaredSize[path] ?? state.data[path].map { Int64($0.count) } ?? -1
        return state.changingSize && state.sizeCalls[path] == 2 ? size + 1 : size
    }
    func readFile(path: String, maxSize: Int) -> Data? {
        state.io("read", path); state.reads += 1
        precondition(maxSize == EaglePropertyListService.maximumDocumentBytes)
        return state.unreadable.contains(path) ? nil : state.data[path]
    }
    func readFileChunk(path: String, count: Int, offset: Int64) -> Data? {
        preconditionFailure("No chunk reads in filtered diagnostics")
    }
    func listDirectory(path: String) -> EagleVFSListResult {
        state.io("list", path)
        if state.failedListing { return .failed(-13) }
        return .listed(state.presentNames.compactMap { file in
            URL(fileURLWithPath: file).deletingLastPathComponent().path == path
                ? EagleVFSDirectoryEntry(name: URL(fileURLWithPath: file).lastPathComponent, isDirectory: false) : nil
        })
    }
}
@MainActor final class EagleAccessManager {
    let state: State
    var selected: Engine
    var sbxready = true, vfsready = true, hasReservation = true
    init(_ state: State) { self.state = state; selected = Engine(state) }
    func fileBrowserReadSnapshot() -> EagleFileBrowserReadSnapshot {
        state.snapshots += 1
        let state = state
        let reservation = hasReservation ? EagleFileBrowserReadReservation(
            generation: state.generation,
            begin: { expected in
                precondition(!Thread.isMainThread)
                state.begins += 1
                guard state.allowBegin, expected == state.generation else { return false }
                precondition(state.active == 0); state.active = 1; state.events.append("begin"); return true
            }, end: {
                precondition(!Thread.isMainThread && state.active == 1)
                state.active = 0; state.ends += 1; state.events.append("end")
            }) : nil
        return EagleFileBrowserReadSnapshot(engine: selected, isVFSReady: vfsready, nativeReservation: reservation)
    }
}
'''


CHECKS = r'''
@main struct Checks {
    typealias Access = EagleMobileGestaltAccess
    @MainActor static func fresh(_ managedRoot: Any = [String: Bool](), _ standardRoot: Any = [String: Bool]()) -> (State, EagleAccessManager) {
        let state = State()
        state.data[managed] = try! PropertyListSerialization.data(fromPropertyList: managedRoot, format: .binary, options: 0)
        state.data[standard] = try! PropertyListSerialization.data(fromPropertyList: standardRoot, format: .binary, options: 0)
        state.presentNames = [managed, standard]
        FileManager.default = FakeFiles(state)
        return (state, EagleAccessManager(state))
    }
    @MainActor static func read(_ manager: EagleAccessManager) async -> Access.GlobalStyleReport {
        let reader = Access.makeGlobalStyleReader(manager: manager)
        return await Task.detached { reader.read() }.value
    }
    static func complete(_ state: State) {
        precondition(state.begins == 1 && state.ends == 1 && state.active == 0)
        precondition(state.events.first == "begin" && state.events.last == "end")
    }
    @MainActor static func main() async {
        precondition(Access.GlobalStyleKey.allCases.map(\.rawValue) == [
            "SolariumForceFallback", "UISolariumForceFallback", "SBDisableGlassDock",
            "SBDisallowGlassButtons", "SBDisallowGlassLockScreen", "com.apple.SwiftUI.DisableSolarium"
        ])
        var groups = 0
        do {
            let (state, manager) = fresh([
                "SolariumForceFallback": true, "UISolariumForceFallback": false,
                "SBDisableGlassDock": 1, "SBDisallowGlassButtons": "true",
                "unrelated-private-key": "MUST_NEVER_LEAVE_READER"
            ] as [String: Any])
            let reader = Access.makeGlobalStyleReader(manager: manager)
            precondition(state.snapshots == 1 && state.events.isEmpty && state.begins == 0)
            let report = await Task.detached { reader.read() }.value
            complete(state); precondition(report.isComplete && report.readings.count == 2)
            let values = report.readings[0].values
            precondition(values.count == 6 && values[.solariumForceFallback] == .boolean(true))
            precondition(values[.uiSolariumForceFallback] == .boolean(false))
            precondition(values[.disableGlassDock] == .invalid && values[.disallowGlassButtons] == .invalid)
            precondition(values[.disallowGlassLockScreen] == .absent && values[.swiftUIDisableSolarium] == .absent)
            precondition(!report.diagnosticLines.joined().contains("MUST_NEVER") && !report.diagnosticLines.joined().contains("unrelated-private"))
            for line in report.diagnosticLines {
                let json = line.components(separatedBy: " values=")[1]
                let dictionary = try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
                precondition(Set(dictionary.keys) == Set(Access.GlobalStyleKey.allCases.map(\.rawValue)))
            }
            // The caller can proceed to a separate inert probe only after the
            // actual snapshot's defer has ended its file reservation.
            precondition(state.active == 0); state.events.append("probe-open")
            precondition(state.events.firstIndex(of: "end")! < state.events.firstIndex(of: "probe-open")!)
            groups += 1
        }
        for key in Access.GlobalStyleKey.allCases {
            let (state, manager) = fresh([key.rawValue: true], [key.rawValue: false])
            let report = await read(manager); complete(state)
            precondition(report.readings[0].values[key] == .boolean(true) && report.readings[1].values[key] == .boolean(false))
            groups += 1
        }
        for bad: Any in [1, 0, 1.0, "false", [true], ["nested": true], Data([1])] {
            let (state, manager) = fresh(["SolariumForceFallback": bad])
            let report = await read(manager); complete(state)
            precondition(report.isComplete && report.readings[0].values[.solariumForceFallback] == .invalid)
            groups += 1
        }
        for root: Any in [[true, false], "not-a-dictionary"] {
            let (state, manager) = fresh(root)
            let report = await read(manager); complete(state)
            precondition(!report.isComplete && report.readings[0].document == .invalid)
            precondition(report.readings[0].values.values.allSatisfy { $0 == .invalid })
            groups += 1
        }
        do {
            let (state, manager) = fresh(); state.data[managed] = Data("broken-plist".utf8)
            let report = await read(manager); complete(state)
            precondition(!report.isComplete && report.readings[0].document == .invalid); groups += 1
        }
        do {
            let (state, manager) = fresh(); state.data = [:]; state.presentNames = []
            let report = await read(manager); complete(state)
            precondition(report.isComplete && report.readings.allSatisfy { $0.document == .missing })
            precondition(report.readings.allSatisfy { $0.values.values.allSatisfy { $0 == .absent } }); groups += 1
        }
        do {
            let (state, manager) = fresh(); state.data = [:]; state.failedListing = true
            let report = await read(manager); complete(state)
            precondition(!report.isComplete && report.readings.allSatisfy { $0.document == .unreadable }); groups += 1
        }
        do {
            let (state, manager) = fresh(); state.unreadable = [managed]; state.failedListing = true; state.localParentEmpty = true
            let report = await read(manager); complete(state)
            precondition(!report.isComplete && report.readings[0].document == .unreadable)
            precondition(report.readings[1].document == .present); groups += 1
        }
        do {
            let (state, manager) = fresh(); state.data[managed] = nil; state.localExisting = [managed]; state.localParentEmpty = true
            let report = await read(manager); complete(state)
            precondition(!report.isComplete && report.readings[0].document == .unreadable); groups += 1
        }
        for size in [Int64(0), Int64(EaglePropertyListService.maximumDocumentBytes + 1)] {
            let (state, manager) = fresh(); state.declaredSize[managed] = size
            let report = await read(manager); complete(state)
            precondition(!report.isComplete && report.readings[0].document == .unreadable && state.reads == 1); groups += 1
        }
        do {
            let (state, manager) = fresh(); state.data[managed] = Data(repeating: 0, count: EaglePropertyListService.maximumDocumentBytes)
            let report = await read(manager); complete(state)
            precondition(!report.isComplete && report.readings[0].document == .invalid && state.reads == 2); groups += 1
        }
        do {
            let (state, manager) = fresh(); state.changingSize = true
            let report = await read(manager); complete(state)
            precondition(!report.isComplete && report.readings.allSatisfy { $0.document == .unreadable }); groups += 1
        }
        for mode in 0..<5 {
            let (state, manager) = fresh()
            if mode == 0 { manager.sbxready = false }
            if mode == 1 { manager.vfsready = false }
            if mode == 2 { manager.hasReservation = false }
            let reader = Access.makeGlobalStyleReader(manager: manager)
            if mode == 3 { state.allowBegin = false }
            if mode == 4 { state.generation += 1 }
            manager.sbxready = true; manager.vfsready = true
            let report = await Task.detached { reader.read() }.value
            precondition(!report.isComplete && state.events.isEmpty && state.ends == 0 && state.active == 0 && state.reads == 0)
            precondition(state.begins == (mode >= 3 ? 1 : 0)); groups += 1
        }
        do {
            let (first, manager) = fresh(["SBDisableGlassDock": true])
            let reader = Access.makeGlobalStyleReader(manager: manager)
            let second = State(); second.data = [managed: first.data[managed]!]
            manager.selected = Engine(second)
            let report = await Task.detached { reader.read() }.value
            complete(first); precondition(second.events.isEmpty && report.readings[0].values[.disableGlassDock] == .boolean(true)); groups += 1
        }
        print("PASS: \(groups) actual filtered-reader groups; strict bool, exact whitelist/domains, caps, missing/unreadable/invalid, captured provider/generation and outer reservation before return")
    }
}
'''


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path)
    args = parser.parse_args()
    if args.output_dir:
        verify(args.output_dir.resolve())
    else:
        with tempfile.TemporaryDirectory(prefix="eagle-global-style-read-") as temporary:
            verify(Path(temporary))
