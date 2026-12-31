#!/usr/bin/env python3
"""Check bounded image statistics and the real Apply success/failure seam.

Synthetic PNGs stay in memory. The fixture never opens a phone/cache/provider.
"""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / app_source_path("EagleServices/Passcode/EaglePasscodeImageDiagnostics.swift")
MANAGER = ROOT / app_source_path("EagleServices/Passcode/EaglePasscodeThemeManager.swift")
BEFORE = ROOT / "build/passcode-image-diagnostics-review-150/source-before" / MANAGER.relative_to(ROOT)


def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    end = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


current_apply = declaration(MANAGER.read_text(), "func applyImage(")
new_branch = '''        let filename = (targetPath as NSString).lastPathComponent.lowercased()
        if EaglePasscodeDigitFilename.digit(in: targetPath) == "0",
           filename.hasSuffix("--white.png") || filename.hasSuffix("--white-bold.png") {
            EaglePasscodeImageDiagnostics.verifiedApplyLines(
                original: original, currentBefore: previous, selected: data
            ).forEach { globallogger.log($0) }
        }
'''
assert current_apply.count(new_branch) == 1
before_apply = current_apply.replace(new_branch, "", 1)
if BEFORE.exists():
    assert before_apply == declaration(BEFORE.read_text(), "func applyImage("), "Apply I/O/rollback changed"
helper_text = HELPER.read_text()
for forbidden in ["FileManager", "URL(", "write(", "UserDefaults", "UIImage", "targetPath", "globallogger"]:
    assert forbidden not in helper_text, f"The pure helper acquired a side effect/input: {forbidden}"

swift = r'''
import Foundation
import CoreGraphics
import ImageIO

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

func png(width: Int, height: Int, alpha: Bool = true,
         sample: (Int, Int) -> UInt8) -> Data {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let index = (y * width + x) * 4
            let a = sample(x, y)
            bytes[index] = a
            bytes[index + 1] = a
            bytes[index + 2] = a
            bytes[index + 3] = a
        }
    }
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    let image = CGImage(width: width, height: height, bitsPerComponent: 8,
        bitsPerPixel: 32, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue |
            (alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    require(CGImageDestinationFinalize(destination), "synthetic PNG encoder failed")
    return data as Data
}

let glyph = png(width: 64, height: 64) { x, y in
    (28..<36).contains(x) && (12..<52).contains(y) ? 255 : 0
}
let ring = png(width: 64, height: 64) { x, y in
    let r2 = (x - 32) * (x - 32) + (y - 32) * (y - 32)
    return (16 * 16...23 * 23).contains(r2) ? 255 : 0
}
let circle = png(width: 64, height: 64) { x, y in
    (x - 32) * (x - 32) + (y - 32) * (y - 32) <= 24 * 24 ? 255 : 0
}
let cash = png(width: 64, height: 64) { x, y in
    if (24..<40).contains(x) && (24..<40).contains(y) { return 255 }
    return (12..<52).contains(x) && (20..<44).contains(y) ? 200 : 0
}
let glyphReport = EaglePasscodeImageDiagnostics.analyze(glyph)!
require(glyphReport.width == 64 && glyphReport.height == 64 && glyphReport.hasAlpha,
        "glyph dimensions/alpha")
require(glyphReport.occupiedPixels == 320 && glyphReport.opaquePixels == 320 &&
        glyphReport.occupiedBounds == .init(x: 28, y: 12, width: 8, height: 40),
        "glyph occupancy/bounds")
require(glyphReport.centerAlpha == 255 && glyphReport.edgePixels == 252 &&
        glyphReport.edgeAlphaMaximum == 0, "glyph center/edge")
let ringReport = EaglePasscodeImageDiagnostics.analyze(ring)!
let circleReport = EaglePasscodeImageDiagnostics.analyze(circle)!
require(ringReport.centerAlpha == 0 && circleReport.centerAlpha == 255 &&
        ringReport.occupiedPixels < circleReport.occupiedPixels &&
        ringReport.edgeAlphaMaximum == 0 && circleReport.edgeAlphaMaximum == 0,
        "ring and opaque circle must remain distinguishable")
let cashReport = EaglePasscodeImageDiagnostics.analyze(cash)!
require(cashReport.occupiedPixels == 960 && cashReport.opaquePixels == 256 &&
        cashReport.occupiedBounds == .init(x: 12, y: 20, width: 40, height: 24) &&
        cashReport.centerAlpha == 255 && cashReport.edgeAlphaMaximum == 0,
        "transparent cash-like pixels must not acquire a baked circle")
print("PASS: synthetic glyph, ring, opaque circle and transparent cash-like alpha statistics")

let transparent = EaglePasscodeImageDiagnostics.analyze(
    png(width: 32, height: 32) { _, _ in 0 })!
require(transparent.occupiedPixels == 0 && transparent.opaquePixels == 0 &&
        transparent.occupiedBounds == nil && transparent.centerAlpha == 0 &&
        transparent.edgeAlphaMean == 0, "fully transparent image")
let rgb = EaglePasscodeImageDiagnostics.analyze(
    png(width: 16, height: 16, alpha: false) { _, _ in 255 })!
require(!rgb.hasAlpha && rgb.occupiedPixels == 256 && rgb.opaquePixels == 256 &&
        rgb.edgeAlphaMinimum == 255 && rgb.edgeAlphaMaximum == 255 && rgb.edgeAlphaMean == 255,
        "RGB image has no alpha channel and decodes opaque")
let single = EaglePasscodeImageDiagnostics.analyze(
    png(width: 1, height: 1) { _, _ in 137 })!
require(single.centerAlpha == 137 && single.edgePixels == 1 &&
        single.edgeAlphaMinimum == 137 && single.edgeAlphaMaximum == 137 &&
        single.edgeAlphaMean == 137, "single pixel edge is counted once")
print("PASS: transparent, RGB/no-alpha and single-pixel edge cases")

require(EaglePasscodeImageDiagnostics.maximumBitmapBytes == 1_048_576, "bitmap allocation ceiling")
let largest = EaglePasscodeImageDiagnostics.analyze(
    png(width: 512, height: 512) { _, _ in 0 })!
require(largest.width == 512 && largest.height == 512, "inclusive dimension limit")
for tooLarge in [png(width: 513, height: 1) { _, _ in 255 },
                 png(width: 1, height: 513) { _, _ in 255 }] {
    require(EaglePasscodeImageDiagnostics.analyze(tooLarge) == nil, "oversized dimensions")
}
for invalid in [Data(), Data("not an image".utf8), Data(glyph.prefix(25)),
                Data(repeating: 0, count: 8 * 1024 * 1024 + 1)] {
    require(EaglePasscodeImageDiagnostics.analyze(invalid) == nil, "invalid/oversized input")
}
let reports = EaglePasscodeImageDiagnostics.verifiedApplyLines(
    original: glyph, currentBefore: ring, selected: cash)
require(reports.count == 3 && reports[0].contains("kind=original ") &&
        reports[1].contains("kind=currentBefore ") && reports[2].contains("kind=selected "),
        "three ordered metadata roles")
require(reports.allSatisfy { $0.hasPrefix("(eagle.passcode.image-diagnostic) ") &&
    !$0.contains("/") && !$0.contains("base64") }, "metadata only")
require(EaglePasscodeImageDiagnostics.verifiedApplyLines(
    original: Data(), currentBefore: Data(), selected: Data()).allSatisfy {
        $0.hasSuffix("available=0")
    }, "diagnostics fail softly for every image role")
print("PASS: malformed/oversize fail soft, 512x512/1MiB bitmap ceiling and metadata-only output")

enum EagleLocalization { static func text(en: String, es: String) -> String { en } }
final class TestLogger {
    var lines: [String] = []
    func log(_ line: String) { lines.append(line) }
}
let globallogger = TestLogger()
class FixtureStorage {
    var current = ring
    var original = glyph
    var events: [String] = []
    var writeFaults: [String] = []
    var unreadable = false
    func preflightFirstBackups(targetPaths: [String]) throws -> [String: Data] {
        events.append("preflight"); return [targetPaths[0]: current]
    }
    func originalDataIfAvailable(targetPath: String) -> Data? {
        events.append("original"); return original
    }
    func originalIsDurableForWrite(_ path: String) -> Bool { events.append("durable"); return true }
    func markOriginalRequired(_ path: String) -> Bool { events.append("mark"); return true }
    func changedSincePreflight() -> NSError { NSError(domain: "fixture", code: 1) }
    func missingOriginal() -> NSError { NSError(domain: "fixture", code: 2) }
    func readTarget(_ path: String, maximumSize: Int) -> Data? {
        events.append("read"); return unreadable ? nil : current
    }
    func writeTarget(_ path: String, data: Data) -> (ok: Bool, message: String) {
        events.append("write")
        let fault = writeFaults.isEmpty ? "" : writeFaults.removeFirst()
        if fault == "drop" { return (true, "dropped") }
        if fault == "fail" { return (false, "failed") }
        current = fault == "partial" ? Data("partial".utf8) : data
        return (fault != "partial", "written")
    }
}
'''
swift += "\nclass BeforeManager: FixtureStorage {\n" + before_apply + "\n}\n"
swift += "\nclass CurrentManager: FixtureStorage {\n" + current_apply + "\n}\n"
swift += r'''
for (path, expectedLines) in [
    ("/fixture/en-0---white.png", 3),
    ("/fixture/en-0---white-bold.png", 3),
    ("/fixture/en-0---WHITE.PNG", 3),
    ("/fixture/en-1---white.png", 0),
    ("/fixture/en-0---mask.png", 0),
    ("/fixture/en-0---offwhite.png", 0),
    ("/fixture/en-0---white-preview.png", 0),
    ("/fixture/0.png", 0),
    ("/fixture-0-/en-1---white.png", 0)
] {
    let before = BeforeManager()
    let current = CurrentManager()
    globallogger.lines = []
    try before.applyImage(data: cash, to: path)
    try current.applyImage(data: cash, to: path)
    require(before.events == current.events && before.current == current.current,
            "success must preserve all existing I/O/order/result")
    require(current.events == ["preflight", "original", "durable", "mark", "read", "write", "read"],
            "a successful diagnostic cannot add provider reads or writes")
    require(globallogger.lines.count == expectedLines, "only literal digit-zero white variants")
    if expectedLines == 3 { require(globallogger.lines == reports, "use only already-read images") }
}
print("PASS: production Apply emits only 0 white/white-bold after success; baseline I/O/order unchanged")

for (faults, empty, stale, unreadable) in [
    (["drop"], false, false, false),
    (["partial"], false, false, false),
    (["partial", "fail"], false, false, false),
    (["fail"], false, false, false),
    ([], true, false, false),
    ([], false, true, false),
    ([], false, false, true)
] {
    let before = BeforeManager()
    let current = CurrentManager()
    before.writeFaults = faults; current.writeFaults = faults
    before.unreadable = unreadable; current.unreadable = unreadable
    globallogger.lines = []
    let selected = empty ? Data() : cash
    let expected = stale ? Data("stale".utf8) : nil
    var beforeError = false
    var currentError = false
    do { try before.applyImage(data: selected, to: "/fixture/en-0---white.png", expectedCurrent: expected) }
    catch { beforeError = true }
    do { try current.applyImage(data: selected, to: "/fixture/en-0---white.png", expectedCurrent: expected) }
    catch { currentError = true }
    require(beforeError && currentError && before.events == current.events &&
            before.current == current.current && globallogger.lines.isEmpty,
            "every error/rollback must remain unchanged and emit no image diagnostics")
}
let malformed = CurrentManager()
globallogger.lines = []
try malformed.applyImage(data: Data("legacy non-image payload".utf8), to: "/fixture/en-0---white.png")
require(malformed.current == Data("legacy non-image payload".utf8) &&
        globallogger.lines.count == 3 && globallogger.lines[2].hasSuffix("available=0"),
        "a diagnostic decode failure must never change Apply success")
print("PASS: write/readback/rollback/preflight failures emit no diagnostics; decode failure cannot change Apply")
'''

with tempfile.TemporaryDirectory(prefix="eagle-passcode-image-diagnostics-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(swift)
    binary = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-warnings-as-errors",
        str(HELPER),
        str(ROOT / app_source_path("EagleCore/Passcode/EaglePasscodeDigitFilename.swift")),
        str(main), "-o", str(binary),
    ], check=True, timeout=90)
    subprocess.run([str(binary)], check=True, timeout=30)
