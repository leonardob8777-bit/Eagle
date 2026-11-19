#!/usr/bin/env python3
"""Check font destinations and exact caller changes without writing system files."""
from pathlib import Path
import subprocess
import tempfile

from eagle_project_paths import app_source_path
from manager_name_test_support import project_previous_manager_source

root = Path(__file__).resolve().parents[1]
reference = '546c23c'
historic_manager_path = 'lara/classes/laramgr.swift'
manager_path = app_source_path('classes/EagleAccessManager.swift')
manager = subprocess.check_output(['git', 'show', f'{reference}:{historic_manager_path}'], cwd=root, text=True)
removed = [
    '    static let fontpath = "/System/Library/Fonts/Core/SFUI.ttf"\n',
    '    static let italicfontpath = "/System/Library/Fonts/Core/SFUIItalic.ttf"\n',
    '    static let monofontpath = "/System/Library/Fonts/Core/SFUIMono.ttf"\n',
]
for line in removed:
    assert manager.count(line) == 1
    manager = manager.replace(line, '', 1)
assert manager == project_previous_manager_source((root / manager_path).read_text()), 'Manager engine or other state changed'
historic_view_path = 'lara/views/tweaks/FontPicker.swift'
view_path = app_source_path('views/tweaks/FontPicker.swift')
before = subprocess.check_output(['git', 'show', f'{reference}:{historic_view_path}'], cwd=root, text=True)
changes = [
    ('laramgr.fontpath', 'EagleFontTargets.standard', 2),
    ('laramgr.monofontpath', 'EagleFontTargets.mono', 1),
    ('laramgr.italicfontpath', 'EagleFontTargets.italic', 1),
    ('private let emojipath = "/System/Library/Fonts/CoreAddition/AppleColorEmoji-160px.ttc"',
     'private let emojipath = EagleFontTargets.emoji', 1),
]
for old, new, count in changes:
    assert before.count(old) == count, old
    before = before.replace(old, new)
assert before == subprocess.check_output(['git', 'show', f'd281128:{historic_view_path}'], cwd=root, text=True), \
    'Reference cut changed font picker flow, destination selection or writes'
current = (root / view_path).read_text()
for target, count in [
    ('EagleFontTargets.standard', 2),
    ('EagleFontTargets.mono', 1),
    ('EagleFontTargets.italic', 1),
    ('EagleFontTargets.emoji', 1),
]:
    assert current.count(target) == count, target
assert all(old not in current for old in ('laramgr.fontpath', 'laramgr.monofontpath', 'laramgr.italicfontpath',
                                                   'EagleAccessManager.fontpath', 'EagleAccessManager.monofontpath', 'EagleAccessManager.italicfontpath'))
print('PASS: manager parity and unchanged font destinations after library extraction', flush=True)

swift = r'''
@main struct Tests {
    nonisolated static func main() {
        precondition(EagleFontTargets.standard == "/System/Library/Fonts/Core/SFUI.ttf")
        precondition(EagleFontTargets.mono == "/System/Library/Fonts/Core/SFUIMono.ttf")
        precondition(EagleFontTargets.italic == "/System/Library/Fonts/Core/SFUIItalic.ttf")
        precondition(EagleFontTargets.emoji == "/System/Library/Fonts/CoreAddition/AppleColorEmoji-160px.ttc")
        print("PASS: four exact font destinations compiled without manager or native engine")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='eagle-font-targets-') as directory:
    folder = Path(directory)
    source = folder / 'Tests.swift'
    source.write_text(swift)
    binary = folder / 'verify'
    subprocess.run([
        'xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
        '-strict-concurrency=complete', '-warnings-as-errors', '-parse-as-library',
        str(root / app_source_path('EagleCore/Fonts/EagleFontTargets.swift')),
        str(source), '-o', str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True, timeout=20)
