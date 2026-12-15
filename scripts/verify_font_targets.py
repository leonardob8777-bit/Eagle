#!/usr/bin/env python3
"""Check font destinations and exact caller changes without writing system files."""
from pathlib import Path
import hashlib
import subprocess
import tempfile

from eagle_project_paths import app_source_path

root = Path(__file__).resolve().parents[1]


def verify_manager_font_boundary(source):
    for forbidden in ('fontpath', 'EagleFontTargets', '/System/Library/Fonts/'):
        assert forbidden.lower() not in source.lower(), 'Font ownership returned to manager: ' + forbidden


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
assert manager == subprocess.check_output(['git', 'show', 'd281128:lara/classes/laramgr.swift'], cwd=root, text=True), \
    'Historical font removal cut changed'
# Keep the historical font-removal cut above and the reviewed engine-boundary
# delta. Later Prepare/VFS capability changes in the manager are covered by
# their own gates; this gate checks font ownership and destinations directly.
reviewed_delta = subprocess.check_output([
    'git', 'diff', '--no-ext-diff', 'a9146bb5', 'e739e0cb', '--', manager_path
], cwd=root)
assert hashlib.sha256(reviewed_delta).hexdigest() == '09f3ea8e9d4ca481ce82e0405752f76a836e19565e46c38b811dd73bb1e62759', \
    'Reviewed manager engine-boundary delta changed'
reviewed = (root / manager_path).read_text()
verify_manager_font_boundary(reviewed)
for injected in (
    'static let fontpath = "replacement.ttf"',
    'EagleFontTargets.standard',
    '/System/Library/Fonts/Other.ttf',
):
    try:
        verify_manager_font_boundary(reviewed + '\n' + injected)
    except AssertionError:
        continue
    raise AssertionError('Accepted manager font ownership: ' + injected)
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
print('PASS: historical font removal, current manager boundary and unchanged picker destinations', flush=True)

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
