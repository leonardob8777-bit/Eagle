#!/usr/bin/env python3
"""Render exact release-note cards in a UI-only simulator app; no native engine."""
from pathlib import Path
import json
import plistlib
import subprocess
import tempfile
import re
import os

from eagle_project_paths import app_source_path
from eagle_bundle_identity import application_configurations


SIMULATOR = os.environ["EAGLE_NOTES_SIMULATOR"]

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT/app_source_path('views/new/EagleBeta10WelcomeView.swift')).read_text()

def declaration(marker):
    assert source.count(marker) == 1, f"Expected one current declaration: {marker}"
    start = source.index(marker)
    opening = source.index('{', start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]

parts = [declaration(m) for m in [
    'private var updatesCard:', 'private var fixesCard:', 'private var transferCard:',
    'private var compatibilityCard:',
    'private func welcomeCard<', 'private func welcomeSectionTitle(', 'private func welcomeRow('
]]
for card, required in zip(parts[:4], (
    ("A new identity for Eagle", "Transfer Eagle data", "Clearer compatibility"),
    ("Dock controls together", "Cleaner Settings", "Animated wallpaper installs"),
    ("Moving from the previous Eagle?", "Do not uninstall the old app first.",
     "Save to Files", "Import on first launch"),
    ("Prepare compatibility", "iOS 17.0–18.7.1", "iOS 16.x remains experimental.",
     "iOS 26.0.2 or newer", "physical Apply and Restore testing"),
)):
    assert all(value in card for value in required), "Current release-note meaning changed"
code = '''import SwiftUI
enum EagleLocalization {
    static func text(en: String, es: String) -> String {
        if ProcessInfo.processInfo.arguments.contains("--vi") { return EagleVietnameseText.translate(en) }
        if ProcessInfo.processInfo.arguments.contains("--ru") { return EagleRussianText.translate(en) }
        if ProcessInfo.processInfo.arguments.contains("--zh") { return EagleChineseText.translate(en) }
        return ProcessInfo.processInfo.arguments.contains("--es") ? es : en
    }
}
@main struct NotesQAApp: App {
    var body: some Scene { WindowGroup { NotesView().preferredColorScheme(.dark) } }
}
struct NotesView: View {
    private let colorScheme: ColorScheme = .dark
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 18) {
                    updatesCard.id("updates")
                    fixesCard.id("fixes")
                    transferCard.id("transfer")
                    compatibilityCard.id("compatibility")
                }.padding(20)
            }
            .background(Color.black)
            .dynamicTypeSize(ProcessInfo.processInfo.arguments.contains("--large") ? .accessibility2 : .large)
            .onAppear {
                let arguments = ProcessInfo.processInfo.arguments
                let section: String? = arguments.contains("--compatibility") || arguments.contains("--bottom")
                    ? "compatibility" : arguments.contains("--transfer") ? "transfer"
                    : arguments.contains("--fixes") ? "fixes" : nil
                if let section {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { proxy.scrollTo(section, anchor: .top) }
                }
            }
        }
    }
''' + '\n'.join(parts) + '\n}\n'
code += (ROOT/app_source_path('EagleAdapters/Appearance/EagleVisualTheme.swift')).read_text()
for icons in ['EagleOptionIcons', 'EagleMarkSpinner', 'EagleLaunchSplash']:
    code += (ROOT/app_source_path(f'views/new/{icons}.swift')).read_text()
for language in ['Chinese', 'Russian', 'Vietnamese']:
    code += (ROOT/app_source_path(f'config/Eagle{language}Text.swift')).read_text()
notes = '\n'.join(parts[:4])
literal = r'"(?:[^"\\]|\\.)*"'
localized = re.findall(r'EagleLocalization\.text\(\s*en:\s*(' + literal + r'),\s*es:\s*(' + literal + r')\s*\)', notes)
assert len(localized) == notes.count('EagleLocalization.text('), 'Release notes need complete English/Spanish literal pairs'
phrases = [json.loads(english) for english, spanish in localized]
assert all(json.loads(english).strip() and json.loads(spanish).strip() for english, spanish in localized)
for language in ['Chinese', 'Russian', 'Vietnamese']:
    table = (ROOT/app_source_path(f'config/Eagle{language}Text.swift')).read_text()
    missing = [phrase for phrase in phrases if json.dumps(phrase, ensure_ascii=False) + ':' not in table]
    assert not missing, f'Missing {language} release-note translations: {missing}'
settings = application_configurations(ROOT/'Eagle.xcodeproj/project.pbxproj')['Release']
directory = Path(tempfile.mkdtemp(prefix='eagle-release-notes-'))
app = directory/'EagleNotesQA.app'
app.mkdir()
(directory/'Notes.swift').write_text(code)
(app/'Info.plist').write_bytes(plistlib.dumps(dict(
    CFBundleIdentifier='local.eagle.release-notes-preview',CFBundleExecutable='EagleNotesQA',
    CFBundleName='Eagle Notes QA',CFBundlePackageType='APPL',CFBundleVersion=str(settings['CURRENT_PROJECT_VERSION']),
    CFBundleShortVersionString=settings['MARKETING_VERSION'],MinimumOSVersion=settings['IPHONEOS_DEPLOYMENT_TARGET'],UIDeviceFamily=[1],
    UILaunchScreen={},UIApplicationSceneManifest={'UIApplicationSupportsMultipleScenes':False})))
sdk=subprocess.check_output(['xcrun','--sdk','iphonesimulator','--show-sdk-path'],text=True).strip()
subprocess.run(['xcrun','swiftc','-parse-as-library','-swift-version','5','-target',
    'arm64-apple-ios16.0-simulator','-sdk',sdk,str(directory/'Notes.swift'),'-o',str(app/'EagleNotesQA')],check=True)
subprocess.run(['codesign','--force','--sign','-',str(app)],check=True)
subprocess.run(['xcrun','simctl','install',SIMULATOR,str(app)],check=True)
print('PREVIEW_APP:', app)
print('PREVIEW_BUNDLE_ID: local.eagle.release-notes-preview')
print('RELEASE_METADATA:', settings['MARKETING_VERSION'], settings['CURRENT_PROJECT_VERSION'])
