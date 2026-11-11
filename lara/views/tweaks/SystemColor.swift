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
    
    let syspath = "/System/Library/PrivateFrameworks/CoreUI.framework/DesignLibrary-iOS.bundle/iOSRepositories/DarkStandard.car"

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
            }
            .onAppear(perform: load)
        }
    }

    func load() {
        let path = syspath
        let url = URL(fileURLWithPath: path)

        do {
            let data = try Data(contentsOf: url)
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

            status = "Loaded \(entries.count) colors"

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

        guard var original = ogdata else {
            status = "No original data"
            return
        }

        guard entries.count == parsedentries.count else {
            status = "Color list changed. Reload before applying."
            return
        }

        for i in 0..<parsedentries.count {
            parsedentries[i].r = entries[i].r
            parsedentries[i].g = entries[i].g
            parsedentries[i].b = entries[i].b
            parsedentries[i].a = entries[i].a
        }

        for e in parsedentries {
            guard e.coloroff >= 0, e.coloroff <= original.count - 4 else {
                status = "Color offset is no longer valid. Reload before applying."
                return
            }
            original[e.coloroff]     = e.b
            original[e.coloroff + 1] = e.g
            original[e.coloroff + 2] = e.r
            original[e.coloroff + 3] = e.a
        }

        let tmp = NSTemporaryDirectory() + "patched.car"
        do {
            try original.write(to: URL(fileURLWithPath: tmp))
        } catch {
            status = "Temp write failed: \(error.localizedDescription)"
            return
        }

        let res = access.writeColors(target: syspath, source: tmp)
        status = res.ok ? "Patched!" : "Failed: \(res.message)"

        try? FileManager.default.removeItem(atPath: tmp)
    }
    
    func clamptouint8(_ value: CGFloat) -> UInt8 {
        UInt8(max(0, min(255, Int(value * 255))))
    }
}
