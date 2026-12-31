#!/usr/bin/env python3
"""Exercise only the reload UIView adapter with fakes and an inert document.

The actual embedded document is not extracted, compiled or executed. No
WebKit/UIKit instance, engine, native reload, device or application is used.
"""
import argparse
from pathlib import Path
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


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-file", type=Path)
    parser.add_argument("--expect-baseline", action="store_true")
    args = parser.parse_args()
    path = args.source_file or ROOT / "EagleSources/views/other/respring.swift"
    adapter = declaration(path.read_text(), "struct respringview:")
    code = PREFIX + adapter + CHECKS
    with tempfile.TemporaryDirectory(prefix="eagle-reload-ui-") as temporary:
        work = Path(temporary)
        source = work / "Checks.swift"
        source.write_text(code)
        binary = work / "verify"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
                        "-warnings-as-errors", "-parse-as-library", str(source), "-o", str(binary)],
                       check=True, timeout=60)
        subprocess.run([str(binary), *(["--expect-baseline"] if args.expect_baseline else [])], check=True, timeout=15)


PREFIX = r'''
import Foundation
@MainActor protocol UIViewRepresentable {
    associatedtype Coordinator = Void
    associatedtype UIViewType
    typealias Context = UIViewRepresentableContext<Self>
    func makeCoordinator() -> Coordinator
    func makeUIView(context: Context) -> UIViewType
    func updateUIView(_ view: UIViewType, context: Context)
}
extension UIViewRepresentable where Coordinator == Void {
    func makeCoordinator() {}
}
@MainActor struct UIViewRepresentableContext<Representable: UIViewRepresentable> {
    let coordinator: Representable.Coordinator
}
@MainActor final class WKWebView {
    private(set) var loads = 0
    func loadHTMLString(_ document: String, baseURL: URL?) {
        precondition(document == "<html><title>inert local fixture</title></html>" && baseURL == nil)
        loads += 1
    }
}
@MainActor final class WKWebpagePreferences { var allowsContentJavaScript = false }
let respringdoc = "<html><title>inert local fixture</title></html>"
'''

CHECKS = r'''
@main struct Checks {
    @MainActor static func main() {
        let subject = respringview()
        let first = UIViewRepresentableContext<respringview>(coordinator: subject.makeCoordinator())
        let firstView = subject.makeUIView(context: first)
        if CommandLine.arguments.contains("--expect-baseline") {
            for _ in 0..<2 { subject.updateUIView(firstView, context: first) }
            precondition(firstView.loads == 2, "Baseline reproduction no longer matches")
            print("REPRODUCED: baseline adapter makes two requests for two UI updates; fake webview and inert document only")
            return
        }
        for _ in 0..<100 { subject.updateUIView(firstView, context: first) }
        precondition(firstView.loads == 1, "One coordinator must issue only one request")
        let second = UIViewRepresentableContext<respringview>(coordinator: subject.makeCoordinator())
        let secondView = subject.makeUIView(context: second)
        for _ in 0..<100 { subject.updateUIView(secondView, context: second) }
        precondition(secondView.loads == 1 && firstView.loads == 1,
                     "A fresh coordinator gets one request without restarting the old one")
        print("PASS: actual UIKit adapter makes one request across100 updates; fresh coordinator makes its own single request")
        print("Fake objects and inert document only; no real WebKit, renderer document, reload or device action")
    }
}
'''


if __name__ == "__main__":
    main()
