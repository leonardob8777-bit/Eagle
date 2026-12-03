import SwiftUI
import Foundation

struct entry: Identifiable {
    let id = UUID()
    let name: String

    let ogr: UInt8
    let ogg: UInt8
    let ogb: UInt8
    let oga: UInt8

    var r: UInt8
    var g: UInt8
    var b: UInt8
    var a: UInt8

    var edited: Bool {
        r != ogr || g != ogg || b != ogb || a != oga
    }

    var color: Color {
        Color(
            red: Double(r)/255,
            green: Double(g)/255,
            blue: Double(b)/255,
            opacity: Double(a)/255
        )
    }

    var hex: String {
        "#" + String(format: "%02X%02X%02X (%02X)", r, g, b, a)
    }
}

struct SystemColor: View {
    @ObservedObject var access: EagleSystemColorAccess
    @State private var entries: [entry] = []
    @State private var status = "Not loaded"
    @State private var ogdata: Data?
    @State private var parsedentries: [EagleSystemColorEntry] = []
    @State private var backupReady = false
    
    let syspath = "/System/Library/PrivateFrameworks/CoreUI.framework/DesignLibrary-iOS.bundle/iOSRepositories/DarkStandard.car"
    private let maximumArchiveSize = 8 * 1024 * 1024

    private var baselineURL: URL? {
        guard let build = eagleSystemBuild(), !build.isEmpty, build.count <= 32,
              build.range(of: "^[A-Za-z0-9]+$", options: .regularExpression) != nil else { return nil }
        let machine = devicemachine()
        guard !machine.isEmpty, machine.count <= 32,
              machine.range(of: "^[A-Za-z0-9,]+$", options: .regularExpression) != nil else { return nil }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("EagleSystemColor/Baselines/\(machine)-\(build)-DarkStandard.car")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(entries.indices, id: \.self) { i in
                        let e = entries[i]
                        
                        HStack {
                            ColorPicker("", selection: Binding(
                                get: { e.color },
                                set: { newColor in
                                    let ui = UIColor(newColor)
                                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                                    ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                                    
                                    entries[i].r = clamptouint8(r)
                                    entries[i].g = clamptouint8(g)
                                    entries[i].b = clamptouint8(b)
                                    entries[i].a = clamptouint8(a)
                                }
                            ))
                            .labelsHidden()
                            .frame(width: 40)
                            
                            VStack(alignment: .leading) {
                                Text(e.name)
                                    .font(.caption)
                                    .bold()
                                
                                Text(e.hex)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                            
                            Spacer()
                        }
                    }
                } footer: {
                    Text("[Respring](https://roooot.dev/respring.html) to apply. \n")
                    + Text(status)
                }
                
                Section {
                    HStack(alignment: .top) {
                        AsyncImage(url: URL(string: "https://github.com/yupa-tt.png")) { image in
                            image
                                .resizable()
                                .scaledToFill()
                        } placeholder: {
                            ProgressView()
                        }
                        .frame(width: 40, height: 40)
                        .clipShape(Circle())
                        
                        VStack(alignment: .leading) {
                            Text("Yupa")
                                .font(.headline)
                            
                            Text("The original [SystemColors Patcher](https://yupa-tt.github.io/SystemColor/).")
                                .font(.subheadline)
                                .foregroundColor(Color.secondary)
                        }
                        
                        Spacer()
                    }
                    .onTapGesture {
                        if let url = URL(string: "https://github.com/yupa-tt"),
                           UIApplication.shared.canOpenURL(url) {
                            UIApplication.shared.open(url)
                        }
                    }
                } header: {
                    Text("Credits")
                }
            }
            .navigationTitle("SystemColors")
            .toolbar {
                Button {
                    apply()
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                }
                .accessibilityLabel("Apply SystemColors")
                .disabled(!backupReady)
                Button {
                    restore()
                } label: {
                    Image(systemName: "arrow.uturn.backward.circle")
                }
                .accessibilityLabel("Restore captured SystemColor baseline")
                .disabled(!backupReady)
            }
            .onAppear(perform: load)
        }
    }

    func load() {
        backupReady = false
        ogdata = nil
        parsedentries = []
        entries = []
        do {
            guard let data = access.readCompleteColors(path: syspath, maximumSize: maximumArchiveSize) else {
                status = "System color archive could not be read completely (8 MB limit)."
                return
            }
            ogdata = data

            let parsed = try EagleSystemColorArchive.parse(data)
            parsedentries = parsed

            entries = parsed.map {
                entry(
                    name: $0.name,
                    ogr: $0.ogr,
                    ogg: $0.ogg,
                    ogb: $0.ogb,
                    oga: $0.oga,
                    r: $0.ogr,
                    g: $0.ogg,
                    b: $0.ogb,
                    a: $0.oga
                )
            }
            if let baselineURL,
               access.saveBaselineIfMissing(data, at: baselineURL, maximumSize: maximumArchiveSize),
               let baseline = access.verifiedBaseline(at: baselineURL, maximumSize: maximumArchiveSize),
               baseline.count == data.count,
               (try? EagleSystemColorArchive.parse(baseline)) != nil {
                backupReady = true
                status = "Loaded \(entries.count) colors. Captured baseline is ready for Restore; it may include older changes."
            } else {
                status = "Loaded \(entries.count) colors. A captured baseline is unavailable; Apply is disabled."
            }

        } catch {
            status = "Failed: \(error.localizedDescription)"
            print(error)
        }
    }

    func apply() {
        guard access.isReady else {
            status = "Eagle access is not ready"
            return
        }

        guard backupReady, let baselineURL,
              let baseline = access.verifiedBaseline(at: baselineURL, maximumSize: maximumArchiveSize),
              (try? EagleSystemColorArchive.parse(baseline)) != nil else {
            status = "A verified captured baseline is required before Apply."
            return
        }

        guard let original = ogdata,
              original.count == baseline.count,
              let previous = access.readCompleteColors(path: syspath, maximumSize: maximumArchiveSize),
              previous == original else {
            status = "System color archive changed. Reload before applying."
            return
        }

        var patched: Data
        do {
            patched = try EagleSystemColorPatch.prepare(
                original: original,
                entries: &parsedentries,
                colors: entries.map { EagleSystemColorChannels(r: $0.r, g: $0.g, b: $0.b, a: $0.a) }
            )
        } catch {
            status = error.localizedDescription
            return
        }

        let outcome = access.writeVerifiedColors(
            target: syspath, previous: previous, desired: patched,
            maximumSize: maximumArchiveSize
        )
        switch outcome {
        case .applied:
            ogdata = patched
            status = "System colors written and read back. Respring to view the effect."
        case .alreadyDesired:
            status = "System colors are already set."
        case .unchanged:
            status = "System color archive was not changed."
        case .recovered:
            status = "Write was not verified. The previous archive was restored."
        case .recoveryUnverified:
            status = "Write and recovery could not be verified. The captured baseline was kept."
        }
    }

    func restore() {
        guard access.isReady, backupReady, let baselineURL,
              let baseline = access.verifiedBaseline(at: baselineURL, maximumSize: maximumArchiveSize),
              (try? EagleSystemColorArchive.parse(baseline)) != nil,
              let previous = access.readCompleteColors(path: syspath, maximumSize: maximumArchiveSize),
              previous.count == baseline.count else {
            status = "Captured baseline or current archive could not be verified. Nothing was changed."
            return
        }

        let outcome = access.writeVerifiedColors(
            target: syspath, previous: previous, desired: baseline,
            maximumSize: maximumArchiveSize
        )
        switch outcome {
        case .applied, .alreadyDesired:
            load()
            status = "Captured SystemColor baseline restored and read back. Respring to view the effect."
        case .unchanged:
            status = "Captured SystemColor baseline was not restored."
        case .recovered:
            status = "Restore was not verified. The previous archive was recovered."
        case .recoveryUnverified:
            status = "Restore and recovery could not be verified. The captured baseline was kept."
        }
    }
    
    func clamptouint8(_ value: CGFloat) -> UInt8 {
        UInt8(max(0, min(255, Int(value * 255))))
    }
}
