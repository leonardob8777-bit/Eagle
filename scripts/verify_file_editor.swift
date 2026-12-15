import Foundation

enum EditorPreview: Equatable {
    case text(String, Bool)
}

final class EditorResources {
    var retained: [URL] = []
    func retainCreatedFile(_ url: URL?) {
        if let url { retained.append(url) }
    }
}

final class EditorIO {
    var calls: [String] = []
    var writes: [Data] = []
    var succeeds: Bool
    var export: URL?

    init(succeeds: Bool, export: URL?) {
        self.succeeds = succeeds
        self.export = export
    }

    func writefile(path: String, data: Data, readsbx: Bool, writevfs: Bool) -> Bool {
        calls.append("write:\(path):\(readsbx):\(writevfs)")
        writes.append(data)
        return succeeds
    }

    func writefile(path: String, data: Data, readsSandbox: Bool, writesVFS: Bool) -> Bool {
        writefile(path: path, data: data, readsbx: readsSandbox, writevfs: writesVFS)
    }

    func preparetemp(item: EagleFileItem, readsbx: Bool, maxbytes: Int64) -> URL? {
        calls.append("export:\(item.path):\(readsbx):\(maxbytes)")
        return export
    }
}

class EditorFixture {
    let item: EagleFileItem
    let readsbx: Bool
    let writevfs: Bool
    let access: EditorIO
    var preview = EditorPreview.text("previous preview", false)
    var msg: EagleFileMessage? = EagleFileMessage(title: "Previous", text: "Previous message")
    var exporturl: URL? = URL(fileURLWithPath: "/fixture/previous-copy")
    var resources = EditorResources()

    init(path: String, sandbox: Bool, vfs: Bool, succeeds: Bool, export: URL?) {
        item = EagleFileItem(path: path, isdir: false)
        readsbx = sandbox
        writevfs = vfs
        access = EditorIO(succeeds: succeeds, export: export)
    }
}

final class ReferenceEditor: EditorFixture {
    var editing = false
    var editable = false
    var text = ""
    var original = ""
}

final class CurrentEditor: EditorFixture {
    var editor = EagleFileEditor()
    var loadCalls = 0
    // The archived parity cases exercise a current VFS session. Stale and
    // missing reservations are covered by verify_fileview_save_generation.py.
    var loadedSnapshot: EditorSession? = EditorSession(accepted: true)

    // The production viewer now re-reads after a successful write. Complete
    // that asynchronous read synchronously in this isolated UI fixture; the
    // content reader and temporary-copy path have their own production tests.
    func load() {
        loadCalls += 1
        preview = .text(editor.text, true)
        if !readsbx {
            exporturl = access.preparetemp(item: item, readsbx: readsbx, maxbytes: 128 * 1024 * 1024)
            resources.retainCreatedFile(exporturl)
        }
    }
}

struct EditorSession {
    let accepted: Bool

    func withCurrentNativeSession<T>(failure: T, operation: () -> T) -> T {
        accepted ? operation() : failure
    }
}

@main struct Checks {
    static func equal(_ previous: ReferenceEditor, _ current: CurrentEditor) throws {
        precondition(previous.editing == current.editor.isEditing)
        precondition(previous.editable == current.editor.isEditable)
        precondition(previous.text == current.editor.text)
        precondition(previous.original == current.editor.originalText)
        precondition(previous.preview == current.preview)
        precondition(previous.msg?.title == current.msg?.title && previous.msg?.text == current.msg?.text)
        precondition(previous.exporturl == current.exporturl)
        precondition(previous.resources.retained == current.resources.retained)
        precondition(previous.access.calls == current.access.calls)
        precondition(previous.access.writes.count == current.access.writes.count)
        for (old, new) in zip(previous.access.writes, current.access.writes) {
            if previous.item.path.hasSuffix(".plist") {
                precondition(old.starts(with: Data("bplist00".utf8)) && new.starts(with: Data("bplist00".utf8)))
                let left = try PropertyListSerialization.propertyList(from: old, options: [], format: nil)
                let right = try PropertyListSerialization.propertyList(from: new, options: [], format: nil)
                precondition(NSDictionary(dictionary: ["value": left]).isEqual(to: ["value": right]))
            } else {
                precondition(old == new)
            }
        }
    }

    static func receive(_ previous: ReferenceEditor, _ current: CurrentEditor, text: String, editable: Bool) {
        previous.text = text
        previous.original = text
        previous.editable = editable
        current.editor.receive(text: text, editable: editable)
    }

    static func main() throws {
        let copy = URL(fileURLWithPath: "/fixture/refreshed-copy")
        let samples: [(String, String, Bool)] = [
            ("notes.txt", "Hello, Eagle 👋\nsecond line", false),
            ("empty.txt", "", false),
            ("case.PLIST", "Unconverted text", false),
            ("name.plist.txt", "Unconverted text", false),
            ("dictionary.plist", "<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>value</key><string>Eagle</string><key>enabled</key><true/></dict></plist>", false),
            ("array.plist", "<?xml version=\"1.0\"?><plist version=\"1.0\"><array><string>Eagle</string><integer>7</integer></array></plist>", false),
            ("legacy.plist", "{ value = Eagle; }", false),
            ("invalid.plist", "{ definitely not a valid property list", true),
            ("empty.plist", "", true),
            ("broken.plist", "<?xml><plist><dict>", true),
        ]
        var cases = 0
        for sandbox in [true, false] {
            for vfs in [true, false] {
                for succeeds in [true, false] {
                    for (name, draft, invalid) in samples {
                        let previous = ReferenceEditor(path: "/fixture/\(name)", sandbox: sandbox, vfs: vfs,
                            succeeds: succeeds, export: vfs ? nil : copy)
                        let current = CurrentEditor(path: previous.item.path, sandbox: sandbox, vfs: vfs,
                            succeeds: succeeds, export: vfs ? nil : copy)
                        receive(previous, current, text: "original contents", editable: true)
                        previous.text = "uncommitted draft"
                        current.editor.text = "uncommitted draft"
                        previous.startedit()
                        current.startedit()
                        try equal(previous, current)
                        precondition(current.editor.text == "original contents" && current.editor.isEditing)
                        previous.text = draft
                        current.editor.text = draft
                        previous.save()
                        current.save()
                        try equal(previous, current)
                        precondition(current.loadCalls == (invalid || !succeeds ? 0 : 1))
                        if invalid {
                            precondition(current.access.calls.isEmpty && current.access.writes.isEmpty)
                            precondition(current.editor.isEditing && current.editor.originalText == "original contents")
                            precondition(current.msg?.text == "Invalid plist format.")
                        } else {
                            precondition(current.access.writes.count == 1)
                            precondition(current.editor.isEditing == !succeeds)
                            precondition(current.editor.originalText == (succeeds ? draft : "original contents"))
                            let expected = ["write:\(previous.item.path):\(sandbox):\(vfs)"]
                                + (succeeds && !sandbox ? ["export:\(previous.item.path):false:134217728"] : [])
                            precondition(current.access.calls == expected)
                        }
                        cases += 1
                    }
                }
            }
        }
        // Read-only begin leaves the draft and previous state intact.
        let previous = ReferenceEditor(path: "/fixture/retry.txt", sandbox: false, vfs: true, succeeds: false, export: copy)
        let current = CurrentEditor(path: previous.item.path, sandbox: false, vfs: true, succeeds: false, export: copy)
        receive(previous, current, text: "original", editable: false)
        previous.text = "draft"
        current.editor.text = "draft"
        previous.startedit()
        current.startedit()
        try equal(previous, current)
        precondition(!current.editor.isEditing && current.editor.text == "draft" && current.access.calls.isEmpty)
        // Failed writes keep the draft; a subsequent success updates state once.
        receive(previous, current, text: "original", editable: true)
        previous.startedit()
        current.startedit()
        previous.text = "retry contents"
        current.editor.text = "retry contents"
        previous.save()
        current.save()
        try equal(previous, current)
        previous.access.succeeds = true
        current.access.succeeds = true
        previous.save()
        current.save()
        try equal(previous, current)
        precondition(current.editor.originalText == "retry contents" && !current.editor.isEditing)
        precondition(current.resources.retained == [copy])
        // Loading preserves the prior editing flag, matching the original viewer.
        previous.startedit()
        current.startedit()
        receive(previous, current, text: "reloaded", editable: false)
        try equal(previous, current)
        precondition(current.editor.isEditing && !current.editor.isEditable && current.editor.text == "reloaded")
        print("PASS: \(cases) save cases match reference, plist validation before writes, UTF-8 data, failed-write retry, export tracking and editor state; writes and export simulated")
    }
}
