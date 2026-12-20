#!/usr/bin/env python3
"""Check the current PosterBoard writer's boundaries and exercise them on scratch files.

This gate deliberately has no historical git or Lara source dependency. The
source checks cover call order that the host fixture cannot exercise without
PosterBoard; the host fixture executes the real refresh, staging and lock code.
"""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration


WRITER_PATH = app_source_path("EagleServices/Wallpapers/EaglePosterBoardWriter.swift")


def require(condition, message):
    if not condition:
        raise AssertionError(message)


def ordered(source, *parts):
    """Require a sequence of safety-relevant calls inside one method."""
    position = 0
    for part in parts:
        offset = source.find(part, position)
        require(offset >= 0, f"Missing or reordered writer operation: {part}")
        position = offset + len(part)


def verify_writer_structure(writer):
    """Pin behavioral boundaries without freezing an ancestor's full source."""
    install = declaration(writer, "    static func install(\n")
    collision = declaration(writer, "    private static func rejectExistingDestination(")
    refresh = declaration(writer, "    static func refreshCollections()")
    refresh_request = declaration(writer, "    private static func requestPosterBoardRefresh()")
    preferences = writer[writer.index("    private static func writeRefreshPreferences("):
                         writer.index("    private static func withStagedDescriptor<T>(")]
    staging = declaration(writer, "    private static func withStagedDescriptor<T>(")
    fingerprint = declaration(writer, "    private static func descriptorFingerprint(")
    importing = declaration(writer, "    private static func importThroughEagleBridge(")

    require("private static let installLock = NSLock()" in writer,
            "Writer lost its shared import lock")
    ordered(install, "guard installLock.try() else", "defer { installLock.unlock() }",
            "let liveContainerID = EaglePosterBoardUUID.discoverAndSave()",
            "let sourceFingerprint = try descriptorFingerprint(at: descriptor)")
    require(install.count("try importThroughEagleBridge(") == 2,
            "Both readable and saved-UUID routes must use the same import bridge")
    ordered(install, 'Application Support/PRBPosterExtensionDataStore',
            '"Extensions"', '"descriptors"',
            "let destinationName = preserveDescriptorName")
    ordered(install, "guard canReadContainer else", "canVerify: false",
            "return PosterBoardInstallResult(destination: destination, wasCreated: true)",
            "guard fm.fileExists(atPath: target.deletingLastPathComponent().path) else",
            "try fm.createDirectory(at: target, withIntermediateDirectories: true)",
            "try rejectExistingDestination(destination)",
            "try importThroughEagleBridge(")
    require("removeItem(at: destination)" not in install,
            "Install must not delete a pre-existing destination to make room")

    # lstat, unlike stat/fileExists, also rejects a dangling destination link.
    ordered(collision, "lstat($0, &state)",
            "if result == 0 { throw AnimatedWallpaperError.descriptorAlreadyExists }",
            "guard errno == ENOENT else { throw AnimatedWallpaperError.installationFailed }")
    require("fileExists(" not in collision and "removeItem(" not in collision,
            "Collision check must neither follow nor delete an existing entry")

    ordered(refresh, 'let languageSelector = NSSelectorFromString("setLanguage:")',
            "settingsUtilities.responds(to: languageSelector)",
            "settingsUtilities.perform(", "languageSelector,")
    ordered(refresh_request, "guard let containerID = posterBoardContainerID() else",
            "try writeRefreshPreferences(at: preferences)")
    ordered(preferences, "existing = try read(preferences)",
            "PropertyListSerialization.propertyList(", "as? [String: Any]",
            "values = dictionary", 'values["PBF_LOCALE_DID_CHANGE"] = false',
            'values["PBF_RESET_FILE_PROTECTIONS"] = true',
            "PropertyListSerialization.data(", "try write(encoded, preferences)")

    ordered(staging, '".eagle-poster-staging-" + UUID().uuidString',
            "try fm.createDirectory(at: root, withIntermediateDirectories: false)",
            "defer { try? fm.removeItem(at: root) }",
            "try fm.copyItem(at: descriptor, to: copy)",
            "let staging = documents.appendingPathComponent(destinationName",
            "try fm.moveItem(at: copy, to: staging)",
            "defer { try? fm.removeItem(at: staging) }",
            "return try operation(staging)")
    require("removeItem(at: descriptor)" not in staging,
            "Staging may only clean its own copies")

    ordered(fingerprint, "descriptor.resolvingSymlinksInPath().standardizedFileURL",
            '"providerInfo.plist"',
            '"versions"', "fm.enumerator(", "values.isRegularFile == true",
            "file.resolvingSymlinksInPath().standardizedFileURL",
            "sha256: try sha256(of: file)",
            "files.sort { $0.relativePath < $1.relativePath }")
    ordered(importing, "let bridge = documents.appendingPathComponent(\".Trash\"",
            "try fm.createSymbolicLink(", "try withStagedDescriptor(",
            "importAttempted = true", "try fm.trashItem(at: staging",
            "guard canVerify else", "guard actual == comparable(destination)",
            "guard fm.fileExists(atPath: destination.path) else",
            "let importedFingerprint = try descriptorFingerprint(at: destination)",
            "guard importedFingerprint == expectedFingerprint else")
    require("if bridgeCreated {" in importing and
            "try? fm.removeItem(at: bridge)" in importing,
            "Writer must release its own temporary .Trash bridge")
    # This only prevents unconditional cleanup on the unverifiable saved-UUID
    # route. It cannot establish ownership of a destination by path; any such
    # cleanup needs a separate race/ownership review.
    if "removeItem(at: destination)" in importing:
        ordered(importing, "if importAttempted && !importCompleted && canVerify",
                "try? fm.removeItem(at: destination)")


def verify_writer_source(repo):
    writer = (repo / WRITER_PATH).read_text()
    verify_writer_structure(writer)
    return writer


def main():
    repo = Path(__file__).resolve().parents[1]
    writer = verify_writer_source(repo)
    fixture = (repo / "scripts/verify_posterboard_safety.swift").read_text()
    with tempfile.TemporaryDirectory(prefix="eagle-poster-safety-") as directory:
        work = Path(directory)
        code = work / "Checks.swift"
        code.write_text(writer + "\n" + fixture)
        binary = work / "verify"
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
            "-default-isolation", "MainActor", "-warnings-as-errors",
            str(repo / app_source_path("EagleCore/Localization/EagleLocalization.swift")),
            str(repo / app_source_path("EagleCore/Wallpapers/EagleAnimatedWallpaperError.swift")),
            str(code), "-o", str(binary),
        ], check=True, timeout=55)
        subprocess.run([str(binary), str(work)], check=True, timeout=20)


if __name__ == "__main__":
    main()
