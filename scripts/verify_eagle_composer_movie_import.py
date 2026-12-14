#!/usr/bin/env python3
"""Run the production Composer movie transfer and shared bounded copier on macOS."""

from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / app_source_path("EagleAdapters/Styles/EagleComposerVideo.swift")).read_text()


def declaration(marker: str) -> str:
    assert SOURCE.count(marker) == 1, marker
    start = SOURCE.index(marker)
    cursor = SOURCE.index("{", start) + 1
    depth = 1
    while depth:
        assert cursor < len(SOURCE), marker
        depth += (SOURCE[cursor] == "{") - (SOURCE[cursor] == "}")
        cursor += 1
    return SOURCE[start:cursor]


def main() -> None:
    drafts = declaration("nonisolated enum EagleComposerDrafts")
    lease = declaration("nonisolated final class EagleComposerImportLease")
    movie = declaration("nonisolated struct EagleComposerMovie: Transferable, Sendable")
    source = """import CoreTransferable
import Darwin
import Foundation
import UniformTypeIdentifiers

enum EagleComposerError: Error, Equatable { case videoTooLarge }

""" + drafts + "\n\n" + lease + "\n\n" + movie + "\n"
    with tempfile.TemporaryDirectory(prefix="eagle-composer-movie-") as temporary:
        fixture = Path(temporary) / "ProductionMovie.swift"
        fixture.write_text(source)
        binary = Path(temporary) / "check"
        subprocess.run([
            "swiftc", "-parse-as-library", "-swift-version", "6",
            str(ROOT / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
            str(fixture), str(ROOT / "scripts/verify_eagle_composer_movie_import.swift"),
            "-o", str(binary),
        ], cwd=ROOT, check=True, timeout=60)
        subprocess.run([str(binary)], cwd=ROOT, check=True, timeout=30)

        # Typecheck the real PhotosPicker representation and call site for iOS.
        stub = Path(temporary) / "ComposerStubs.swift"
        stub.write_text("""import UIKit

nonisolated enum EagleComposerError: Error {
    case unsupportedSelection, photoTooLarge, videoTooLarge, videoFrameFailed
}
nonisolated enum EagleComposerSourceKind { case photo, video }
nonisolated struct EagleComposerAnalysis {
    @MainActor static func analyze(_ image: UIImage, sourceKind: EagleComposerSourceKind) throws -> Self {
        Self()
    }
}
nonisolated enum EagleComposerFocusAnalyzer {
    static func videoFrameScore(_ image: UIImage) -> Double { 0 }
}
extension UIImage {
    nonisolated var composerNormalized: UIImage { self }
}
""")
        sdk = subprocess.check_output(
            ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True
        ).strip()
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-swift-version", "5",
            "-default-isolation", "MainActor", "-strict-concurrency=complete",
            "-warnings-as-errors", "-typecheck", "-target", "arm64-apple-ios16.0",
            "-sdk", sdk,
            str(ROOT / app_source_path("EagleCore/Networking/EagleBoundedDownloadedData.swift")),
            str(ROOT / app_source_path("EagleAdapters/Styles/EagleComposerFrameBatch.swift")),
            str(ROOT / app_source_path("EagleAdapters/Styles/EagleComposerVideo.swift")),
            str(ROOT / app_source_path("EagleAdapters/Styles/EagleComposerMediaImport.swift")),
            str(stub),
        ], cwd=ROOT, check=True, timeout=60)


if __name__ == "__main__":
    main()
