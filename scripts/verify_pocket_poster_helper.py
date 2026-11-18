#!/usr/bin/env python3
"""Exercise the optional Pocket Poster hash bridge with disposable containers."""

from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile


root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="eagle-pocket-poster-qa-") as directory:
    work = Path(directory)
    main = work / "main.swift"
    main.write_text(
        r'''
import Foundation

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let dataRoot = root.appendingPathComponent("Data", isDirectory: true)
let bundleRoot = root.appendingPathComponent("Bundle", isDirectory: true)
try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: bundleRoot, withIntermediateDirectories: true)

func addApp(_ bundleID: String, executable: String, folder: String) throws {
    let data = dataRoot.appendingPathComponent(folder, isDirectory: true)
    try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
    let metadata = data.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
    let metadataData = try PropertyListSerialization.data(
        fromPropertyList: ["MCMMetadataIdentifier": bundleID], format: .xml, options: 0
    )
    try metadataData.write(to: metadata)

    let bundle = bundleRoot.appendingPathComponent(folder, isDirectory: true)
        .appendingPathComponent("Test.app", isDirectory: true)
    try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
    let infoData = try PropertyListSerialization.data(
        fromPropertyList: ["CFBundleIdentifier": bundleID, "CFBundleExecutable": executable],
        format: .xml, options: 0
    )
    try infoData.write(to: bundle.appendingPathComponent("Info.plist"))
}

try addApp("com.apple.PosterBoard", executable: "PosterBoard", folder: "board")
try addApp("com.apple.CarPlayWallpaper", executable: "CarPlay", folder: "car")
try addApp("com.leemin.Pocket-Poster", executable: "Pocket Poster", folder: "pocket")
let documents = dataRoot.appendingPathComponent("pocket/Documents", isDirectory: true)
try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)

var logs: [String] = []
let installed = EaglePocketPosterHelper.installHashes(
    isPhone: true, dataFolder: dataRoot.path, bundleFolder: bundleRoot.path
) { logs.append($0) }
require(installed, "Phone hash bridge failed")
let posterHash = documents.appendingPathComponent("NuggetPosterBoardHash")
let carHash = documents.appendingPathComponent("NuggetCarPlayWallpaperHash")
let posterValue = try String(contentsOf: posterHash, encoding: .utf8)
let carValue = try String(contentsOf: carHash, encoding: .utf8)
require(posterValue == "board", "PosterBoard hash differs")
require(carValue == "car", "CarPlay hash differs")
require(logs.filter { $0.hasPrefix("Wrote hash ") }.count == 2, "Hash logging differs")

try FileManager.default.removeItem(at: carHash)
logs.removeAll()
require(EaglePocketPosterHelper.installHashes(
    isPhone: false, dataFolder: dataRoot.path, bundleFolder: bundleRoot.path
) { logs.append($0) }, "Tablet hash bridge failed")
require(!FileManager.default.fileExists(atPath: carHash.path), "Tablet wrote a CarPlay hash")
require(logs.filter { $0.hasPrefix("Wrote hash ") }.count == 1, "Tablet hash logging differs")

try FileManager.default.removeItem(at: documents)
logs.removeAll()
require(!EaglePocketPosterHelper.installHashes(
    isPhone: true, dataFolder: dataRoot.path, bundleFolder: bundleRoot.path
) { logs.append($0) }, "Missing Documents directory should fail")
require(logs.contains { $0.hasPrefix("Error with Pocket Poster Helper:") }, "Write failure log changed")
print("PASS: Pocket Poster hashes, phone scope and write failure")
'''
    )
    binary = work / "verify"
    subprocess.run(
        [
            "xcrun", "swiftc", "-swift-version", "5",
            str(root / app_source_path("EagleServices/Wallpapers/EaglePocketPosterHelper.swift")),
            str(main), "-o", str(binary),
        ],
        check=True,
    )
    subprocess.run([str(binary), str(work)], check=True)
