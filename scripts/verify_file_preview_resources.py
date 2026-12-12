#!/usr/bin/env python3
"""Check preview ownership and partial-copy cleanup with temporary files and simulated reads."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration
from verify_file_preview_loader import verify_source_migration
from verify_file_reader import content_reader_methods

root = Path(__file__).resolve().parents[1]
view_path = "lara/views/fm/FileView.swift"
helpers_path = "lara/views/fm/FileSystemHelpers.swift"
reference = "f8db7a0"

def previous(path):
    return subprocess.check_output(["git", "show", f"{reference}:{path}"], cwd=root, text=True)

# Validate the current loader extraction, then compare its reference sources
# with the earlier ownership migration. Runtime cleanup uses current access code.
view, helpers = verify_source_migration(root)
expected = previous(view_path)
expected = expected.replace(
    "    @State private var preview: santanderpreview = .loading\n",
    "    @State private var preview: santanderpreview = .loading\n"
    "    @State private var resources = EagleFilePreviewResources()\n",
    1,
)
expected = expected.replace(
    "    private func load() {\n        preview = .loading",
    "    private func load() {\n        let resources = resources\n"
    "        let request = resources.begin()\n        preview = .loading",
    1,
)
expected = expected.replace(
    "            DispatchQueue.main.async {\n                preview = loaded.preview",
    """            DispatchQueue.main.async {
                var createdFiles: [URL] = []
                if !readsbx {
                    if let outurl { createdFiles.append(outurl) }
                    if case let .media(url) = loaded.preview { createdFiles.append(url) }
                }
                guard resources.accept(request, createdFiles: createdFiles) else { return }
                preview = loaded.preview""",
    1,
)
expected = expected.replace(
    "                exporturl = santanderfs.preparetemp(item: item, readsbx: readsbx, maxbytes: 128 * 1024 * 1024)\n",
    "                exporturl = santanderfs.preparetemp(item: item, readsbx: readsbx, maxbytes: 128 * 1024 * 1024)\n"
    "                resources.retainCreatedFile(exporturl)\n",
    1,
)
expected = expected.replace(
    declaration(expected, "    private func cleanup()"),
    "    private func cleanup() {\n        resources.close()\n    }",
    1,
)
assert view == expected, "Viewer ownership, reader bindings, edit handling or export wiring changed"

expected_helpers = previous(helpers_path)
before = declaration(expected_helpers, "static func preparetemp(")
after = before.replace(
    "        FileManager.default.createFile(atPath: url.path, contents: nil)",
    """        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { return nil }
        var completed = false
        defer {
            if !completed {
                try? FileManager.default.removeItem(at: url)
            }
        }""",
    1,
).replace("        return url\n", "        completed = true\n        return url\n", 1)
assert helpers == expected_helpers.replace(before, after, 1)
# Only the temporary destination and native reads are simulated. The methods
# and app callback bodies come from the production content-access sources.
methods = content_reader_methods(root, "copyRoot")
fixture = (root / "scripts/verify_file_preview_resources.swift").read_text()
fixture += "\n@MainActor extension CopyFixture {\n" + methods + "\n}\n"
with tempfile.TemporaryDirectory(prefix="eagle-preview-ownership-") as directory:
    work = Path(directory)
    source = work / "Fixture.swift"
    source.write_text(fixture)
    executable = work / "verify"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
        "-strict-concurrency=complete", "-warnings-as-errors", "-parse-as-library",
        str(source), str(root / app_source_path("EagleAdapters/Files/EagleFilePreviewResources.swift")),
        str(root / app_source_path("EagleAdapters/Files/EagleFileReader.swift")),
        str(root / app_source_path("EagleCore/Files/EagleFileItem.swift")),
        str(root / app_source_path("EagleCore/Access/EagleVFSOperationGate.swift")),
        "-o", str(executable),
    ], check=True, timeout=55)
    subprocess.run([str(executable), str(work)], check=True, timeout=20)
