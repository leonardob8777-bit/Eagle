//
//  dirtyZeroView.swift
//  Eagle
//
//  Created by lunginspector on 5/14/26.
//

import SwiftUI

struct dirtyZeroView: View {
    @ObservedObject var access: EagleDirtyZeroAccess
    @AppStorage("tweakArray") var tweakArray: [ZeroSection] = TweakArray.tweaks
    @AppStorage("enableRiskyTweaks") var enableRiskyTweaks: Bool = false
    
    var body: some View {
        NavigationStack {
            List {
                Section(header: HeaderLabel(text: "Actions", icon: "wrench.and.screwdriver"), footer: Text("dirtyZero zeroes full system file mappings. Eagle has no verified restore for these tweaks, and a reboot has not been confirmed to restore every effect. Based on [jailbreak.party](https://jailbreak.party); also available as a [separate app](https://github.com/jailbreakdotparty/dirtyZero).")) {
                    Button("Apply Tweaks", action: {
                        applyTweaks()
                    })
                    Button("Respring", action: {
                        access.requestRespring()
                    })
                    Toggle("Enable Risky Tweaks", isOn: $enableRiskyTweaks)
                }
                
                ListedTweaksSection
            }
            .navigationTitle("dirtyZero")
        }
    }
    
    private var ListedTweaksSection: some View {
        ForEach($tweakArray) { $section in
            if (section.name == "Risky Tweaks" && enableRiskyTweaks) || section.name != "Risky Tweaks" {
                Section(header: HeaderDropdown(text: section.name, icon: section.icon, isExpanded: $section.isExpanded, useItemCount: true, itemCount: section.tweaks.count)) {
                    if section.isExpanded {
                        ForEach($section.tweaks) { $tweak in
                            if (doubleSystemVersion() >= tweak.minSupportedVersion && doubleSystemVersion() <= tweak.maxSupportedVersion) || weonadebugbuild_pjbweouttahereexclamationmark {
                                PlainToggle(text: tweak.name, icon: tweak.icon, isOn: $tweak.isOn)
                            }
                        }
                    }
                }
            }
        }
    }
    
    func applyTweaks() {
        guard !isunsupported() else {
            Alertinator.shared.notice(title: "dirtyZero", body: "This device or iOS version is not admitted by the access engine.", succeeded: false)
            return
        }
        guard access.isVFSReady else {
            Alertinator.shared.notice(title: "dirtyZero", body: "VFS is not ready.", succeeded: false)
            return
        }

        let savedCount = tweakArray.flatMap { $0.tweaks }.filter(\.isOn).count
        let tweaks = TweakArray.eligibleSelections(
            saved: tweakArray,
            version: doubleSystemVersion(),
            allowRisky: enableRiskyTweaks
        )
        let skippedCount = max(0, savedCount - tweaks.count)
        guard !tweaks.isEmpty else {
            Alertinator.shared.notice(title: "dirtyZero", body: "No selected tweak is eligible on this device and iOS version.", succeeded: false)
            return
        }

        var successCount = 0
        var failCount = 0
        
        for tweak in tweaks {
            for path in tweak.paths {
                if access.zero(at: path, fullFile: true) {
                    successCount += 1
                } else {
                    failCount += 1
                }
            }
        }

        if failCount == 0 {
            let detail = skippedCount == 0
                ? "The VFS operations returned success. Respring to check for a visible effect."
                : "The VFS operations returned success; \(skippedCount) saved selection(s) were skipped because they are not eligible here. Respring to check the effect."
            Alertinator.shared.alert(title: "Eligible VFS operations finished", body: detail, actionLabel: "Respring", action: {
                access.requestRespring()
            })
        } else {
            Alertinator.shared.notice(title: "dirtyZero finished with errors", body: "\(successCount) VFS operation(s) reported success, \(failCount) failed, and \(skippedCount) saved selection(s) were skipped. No batch restore is available.", succeeded: false)
        }
    }
}

// allows us to put arrays into AppStorage
extension Array: @retroactive RawRepresentable where Element: Codable {
    public init?(rawValue: String) {
        guard let data = rawValue.data(using: .utf8),
              let result = try? JSONDecoder().decode([Element].self, from: data)
        else {
            return nil
        }
        self = result
    }
    
    public var rawValue: String {
        guard let data = try? JSONEncoder().encode(self),
              let result = String(data: data, encoding: .utf8)
        else {
            return "[]"
        }
        return result
    }
}
