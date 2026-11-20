from eagle_font_catalog_deltas import project_catalog_view, project_catalog_downloads

"""Expected font validation and localization changes for earlier extraction parity checks."""
def font_view(source):
    source = source.replace('LaraL10n.', 'EagleLocalization.')
    source = source.replace("            if iddownloaded, let localurl {\n                let success", """            if iddownloaded, let localurl {
                guard EagleFontRepositoryTransport.isFont(at: localurl) else {
                    Task { await repostore.dlfont(font, repo: repo) }
                    return
                }
                let success""", 1)
    source = source.replace("                let success = access.write(target: emojipath, source: localurl.path)", """                guard EagleFontRepositoryTransport.isFont(at: localurl) else {
                    Task { await repostore.dlemoji(emoji, repo: repo) }
                    return
                }
                let success = access.write(target: emojipath, source: localurl.path)""", 1)
    needle = '                                let success = access.write(target: selectedTarget.path, source: font.path)'
    return project_catalog_view(source.replace(needle, '''                                guard EagleFontRepositoryTransport.isFont(at: URL(fileURLWithPath: font.path)) else {
                                    access.record("Selected file is not a readable font")
                                    EagleNotifications.shared.result(false, title: EagleLocalization.text(en: "Fonts", es: "Fuentes"), message: EagleLocalization.text(en: "The selected file is not a readable font.", es: "El archivo seleccionado no es una fuente válida."))
                                    return
                                }
''' + needle, 1))

def font_store(source):
    return project_catalog_downloads(source.replace('if FileManager.default.fileExists(atPath: localurl.path) { return }',
                          'if EagleFontRepositoryTransport.isFont(at: localurl) { return }').replace(
        '            let tempurl = try await transport.download(remoteurl)\n            let fm',
        '            let tempurl = try await transport.download(remoteurl)\n            defer { try? FileManager.default.removeItem(at: tempurl) }\n            try EagleFontRepositoryTransport.validateFont(at: tempurl)\n            let fm'))
