//
//  CreditsView.swift
//
//  Created by lunginspector on 5/9/26.
//

import SwiftUI

struct CreditsView: View {
    var body: some View {
        List {
                LinkCreditCell(name: "rit3zh", description: "Dynamic notification interaction · native Eagle adaptation", url: "https://github.com/rit3zh/expo-dynamic-notifications") {
                    CreditSymbolIcon(systemName: "bell.badge.fill")
                }
                LinkCreditCell(
                    name: "roooot",
                    description: EagleLocalization.text(
                        en: "Lead developer of Lara",
                        es: "Desarrollador principal de Lara"
                    ),
                    url: "https://github.com/rooootdev"
                ) {
                    LinkCreditIcon(url: "https://github.com/rooootdev.png")
                }
                LinkCreditCell(name: "wh1te4ever", description: "Made darksword-kexploit-fun", url: "https://github.com/wh1te4ever") {
                    LinkCreditIcon(url: "https://github.com/wh1te4ever.png")
                }
                LinkCreditCell(name: "Duy Tran", description: "Various remotecall-related improvements and features", url: "https://github.com/khanhduytran0") {
                    LinkCreditIcon(url: "https://github.com/khanhduytran0.png")
                }
                LinkCreditCell(name: "AppInstalleriOS", description: "Helped me with offsets and lots of other stuff", url: "https://github.com/AppInstalleriOSGH") {
                    LinkCreditIcon(url: "https://github.com/AppInstalleriOSGH.png")
                }
                LinkCreditCell(name: "jailbreak.party", description: "dirtyZero Tweaks", url: "https://github.com/jailbreakdotparty") {
                    LinkCreditIcon(url: "https://github.com/jailbreakdotparty.png")
                }
                LinkCreditCell(name: "lunginspector", description: "Frontend rewrite", url: "https://github.com/lunginspector") {
                    LinkCreditIcon(url: "https://github.com/lunginspector.png")
                }
                LinkCreditCell(name: "Jurre", description: "EditorView, PocketPoster Helper, various improvements", url: "https://github.com/jurre111") {
                    LinkCreditIcon(url: "https://github.com/jurre111.png")
                }
                LinkCreditCell(name: "neon", description: "Respring Script, zipmgr, fixing Passcode Themes, and adding App Decryption", url: "https://github.com/neonmodder123") {
                    LinkCreditIcon(url: "https://github.com/neonmodder123.png")
                }
                LinkCreditCell(name: "Skadz", description: "Respring Method", url: "https://github.com/skadz108") {
                    LinkCreditIcon(url: "https://github.com/skadz108.png")
                }
                LinkCreditCell(name: "hxhlb", description: "Various bug fixes", url: "https://github.com/hxhlb") {
                    LinkCreditIcon(url: "https://github.com/hxhlb.png")
                }
                LinkCreditCell(name: "leminlimez", description: "Pocket Poster import flow and various Cowabunga tweaks", url: "https://github.com/leminlimez/Pocket-Poster") {
                    LinkCreditIcon(url: "https://github.com/leminlimez.png")
                }
        }
        .navigationTitle(EagleLocalization.text(en: "Credits", es: "Créditos"))
    }
}

/// A symbol credit drawn in the same 40 pt circle and edge as the GitHub avatars, so its name and
/// description start on the same line as every other row. Appearance only.
private struct CreditSymbolIcon: View {
    var systemName: String

    var body: some View {
        let disc = Image(systemName: systemName)
            .font(.system(size: 17, weight: .semibold))
            .frame(width: 40, height: 40)
            .background(Color(.tertiarySystemFill), in: Circle())

        if #available(iOS 19.0, *) {
            disc
                .glassEffect(.regular, in: Circle())
        } else {
            disc
                .overlay {
                    Circle()
                        .stroke(Color.primary.opacity(0.2), lineWidth: 1)
                }
        }
    }
}
