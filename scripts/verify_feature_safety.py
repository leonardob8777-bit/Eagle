#!/usr/bin/env python3
"""Focused font and Composer selection regressions; no network or device operations."""
from pathlib import Path
from eagle_project_paths import app_source_path
import subprocess
import tempfile
from verify_eagle_core_module_build import declaration

root = Path(__file__).resolve().parents[1]
coordinator = declaration((root / app_source_path('EagleAdapters/Styles/EagleComposerRenderCoordinator.swift')).read_text(),
                          '@MainActor\nfinal class EagleComposerSelectionCoordinator:')
view = (root / app_source_path('views/styles/EagleComposerView.swift')).read_text()
assert 'selectionCoordinator.load(' in view
on_disappear = declaration(view, '.onDisappear')
assert 'selectionCoordinator.cancel()' in on_disappear and 'pickerItem = nil' in on_disappear
assert 'selectionCoordinator.cancel()\n                                    pickerItem = nil' in view
assert 'Task { await process(item) }' not in view
font = (root / app_source_path('EagleAdapters/Fonts/EagleFontRepositoryTransport.swift')).read_text()
assert font.count('try requireSuccess(response)') == 2
assert 'try validateFont(at: file)' in font
fixture = (root / 'scripts/verify_feature_safety.swift').read_text() + '\n' + coordinator + '\n'
with tempfile.TemporaryDirectory(prefix='eagle-feature-safety-') as directory:
    work = Path(directory)
    source = work / 'Checks.swift'
    source.write_text(fixture)
    binary = work / 'verify'
    subprocess.run(['xcrun','swiftc','-swift-version','5','-default-isolation','MainActor',
                    '-strict-concurrency=complete','-warnings-as-errors','-parse-as-library',
                    str(root / app_source_path('EagleCore/Fonts/EagleFontRepositorySettings.swift')),
                    str(root / app_source_path('EagleCore/Networking/EagleBoundedDownloadedData.swift')),
                    str(root / app_source_path('EagleAdapters/Fonts/EagleFontRepositoryTransport.swift')),
                    str(root / app_source_path('EagleAdapters/Fonts/EagleBundledFontCatalog.swift')),
                    str(root / app_source_path('EagleServices/Fonts/EagleFontRepositoryStore.swift')),
                    str(source),'-o',str(binary)],check=True,timeout=90)
    subprocess.run([str(binary),str(work)],check=True,timeout=30)
