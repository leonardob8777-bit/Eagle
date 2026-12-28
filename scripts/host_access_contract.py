"""Compose later constructor and localization name changes without masking host UI or gates."""

LEGACY_LINK_GATES = {
    'RemoteCall Customizer': ('!mgr.rcready', '!mgr.dsready || !mgr.rcready'),
    'Liquid Glass': ('!mgr.vfsready', '!mgr.dsready || !mgr.vfsready'),
    'SpringBoard Customizer': ('!mgr.vfsready', '!mgr.dsready || !mgr.vfsready'),
    'App Decrypt': ('!mgr.sbxready', '!mgr.dsready || !mgr.sbxready'),
    '3 App Bypass': ('!mgr.sbxready', '!mgr.dsready || !mgr.sbxready'),
    'Unblacklist': ('!mgr.sbxready', '!mgr.dsready || !mgr.sbxready'),
    'JIT Enabler': ('!mgr.sbxready', '!mgr.dsready || !mgr.sbxready'),
    'dirtyZero': ('!mgr.vfsready', '!mgr.dsready || !mgr.vfsready'),
    'Show Hidden Icons': ('!mgr.sbxready && !mgr.vfsready',
                          '!mgr.dsready || (!mgr.sbxready && !mgr.vfsready)'),
    'MobileGestalt': ('!mgr.sbxready', '!mgr.dsready || !mgr.sbxready'),
    'Font Overwrite': ('!mgr.vfsready', '!mgr.dsready || !mgr.vfsready'),
    'SystemColor Patcher': ('!mgr.sbxready || !mgr.vfsready',
                            '!mgr.dsready || !mgr.sbxready || !mgr.vfsready'),
    'VarClean': ('!mgr.sbxready', '!mgr.dsready || !mgr.sbxready'),
    'Custom Overwrite': ('!mgr.vfsready', '!mgr.dsready || !mgr.vfsready'),
}

def normalize_tweaks_host(source):
    # Each individual access test still proves its own original constructor cut.
    # Later independently tested feature cuts only change these exact arguments;
    # labels, feature policy, readiness gates and every other byte stay compared.
    legacy = {
        'VarCleanView()': 'VarCleanView(access: .legacy(manager: mgr))',
        'WhitelistView()': 'WhitelistView(access: .legacy(manager: mgr))',
        'CustomView(mgr: mgr)': 'CustomView(access: .legacy(manager: mgr))',
        'SystemColor(mgr: mgr)': 'SystemColor(access: .legacy(manager: mgr))',
        'OTAView()': 'OTAView(access: .live)',
        'OTAView(mgr: mgr)': 'OTAView(access: .live)',
        'ScreenTimeView()': 'ScreenTimeView(access: .live)',
        'ScreenTimeView(mgr: mgr)': 'ScreenTimeView(access: .live)',
        'ShowHiddenIconsView(mgr: mgr)': 'ShowHiddenIconsView(access: .legacy(manager: mgr))',
        'ShowHiddenIconsView()': 'ShowHiddenIconsView(access: .legacy(manager: mgr))',
        'LiquidGlassView()': 'LiquidGlassView(access: .legacy(manager: mgr))',
        'LiquidGlassView(mgr: mgr)': 'LiquidGlassView(access: .legacy(manager: mgr))',
        'GestaltView(mgr: mgr)': 'GestaltView(access: .legacy(manager: mgr))',
        'FontPicker(mgr: mgr)': 'FontPicker(access: .legacy(manager: mgr))',
        'PasscodeView(mgr: mgr)': 'PasscodeView(access: .legacy(manager: mgr))',
        'SpringBoardView(mgr: mgr)': 'SpringBoardView(access: .legacy(manager: mgr))',
        'DecryptView()': 'DecryptView(access: .legacy(manager: mgr))',
        'AppsView()': 'AppsView(engine: .legacy(manager: mgr))',
        'dirtyZeroView()': 'dirtyZeroView(access: .legacy(manager: mgr))',
        'ToolsView()': 'ToolsView(access: .legacy(manager: mgr))',
    }
    for old, new in legacy.items():
        source = source.replace(old, new)
    # Card and Passcode can open to probe an independent file provider. Their
    # Apply/Restore buttons still perform their own capability checks.
    source = source.replace(
        'NavigationLink("Card Overwrite", destination: CardView())\n'
        '                            .disabled(!mgr.vfsready)',
        'NavigationLink("Card Overwrite", destination: CardView())',
    )
    source = source.replace(
        'NavigationLink("Card Overwrite", destination: CardView())\n'
        '                            .disabled(!mgr.sbxready)',
        'NavigationLink("Card Overwrite", destination: CardView())',
    )
    # Passcode can open to configure its separate file-access probe. Apply and
    # Restore remain gated inside PasscodeView by the selected capability.
    source = source.replace(
        'NavigationLink("Passcode Theme", destination: PasscodeView(access: .legacy(manager: mgr)))\n'
        '                            .disabled(!mgr.sbxready)',
        'NavigationLink("Passcode Theme", destination: PasscodeView(access: .legacy(manager: mgr)))',
    )
    # Move the old List-wide DarkSword gate to every other link. Each route
    # retains its previous feature-specific readiness check as well.
    for label, (old_gate, new_gate) in LEGACY_LINK_GATES.items():
        anchor = f'NavigationLink("{label}", destination:'
        assert source.count(anchor) == 1, label
        start = source.index(anchor)
        gate_start = source.index('\n', start) + 1
        expected = f'                            .disabled({old_gate})'
        assert source.startswith(expected, gate_start), label
        source = source[:gate_start] + source[gate_start:].replace(
            expected, f'                            .disabled({new_gate})', 1
        )
    for label, destination in (
        ('OTA Updates', 'OTAView(access: .live)'),
        ('Screen Time', 'ScreenTimeView(access: .live)'),
    ):
        anchor = f'destination: {destination}\n                        )'
        assert source.count(anchor) == 1, label
        source = source.replace(anchor, anchor + '\n                        .disabled(!mgr.dsready)')
    extra = 'NavigationLink("Extra Tools", destination: ToolsView(access: .legacy(manager: mgr)))'
    assert source.count(extra) == 1
    source = source.replace(extra, extra + '\n                        .disabled(!mgr.dsready)')
    global_gate = '            .disabled(!mgr.dsready)\n            .navigationTitle("Tweaks")'
    assert source.count(global_gate) == 1
    source = source.replace(global_gate, '            .navigationTitle("Tweaks")')
    return source.replace('LaraL10n.', 'EagleLocalization.').replace(
        'OTAView(access: .live)', 'OTAView(access: .selected(manager: mgr))'
    ).replace(
        'ScreenTimeView(access: .live)', 'ScreenTimeView(access: .selected(manager: mgr))'
    )


def assert_tweaks_host_gate_scope(source):
    """Only Card and Passcode may open while DarkSword is not prepared."""
    assert '            .disabled(!mgr.dsready)\n            .navigationTitle("Tweaks")' not in source
    for label in ('Passcode Theme', 'Card Overwrite'):
        anchor = f'NavigationLink("{label}", destination:'
        assert source.count(anchor) == 1, label
        start = source.index(anchor)
        line_end = source.index('\n', start)
        assert source[line_end + 1:].lstrip().startswith('}'), label
    for label, (_, gate) in LEGACY_LINK_GATES.items():
        anchor = f'NavigationLink("{label}", destination:'
        assert source.count(anchor) == 1, label
        start = source.index(anchor)
        line_end = source.index('\n', start)
        assert source[line_end + 1:].startswith(f'                            .disabled({gate})'), label
    for destination in ('OTAView(access: .selected(manager: mgr))',
                        'ScreenTimeView(access: .selected(manager: mgr))'):
        assert source.count(f'destination: {destination}\n                        )\n'
                            '                        .disabled(!mgr.dsready)') == 1, destination
    assert source.count('NavigationLink("Extra Tools", destination: ToolsView(access: .legacy(manager: mgr)))\n'
                        '                        .disabled(!mgr.dsready)') == 1
