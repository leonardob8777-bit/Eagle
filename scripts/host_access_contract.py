"""Compose later constructor and localization name changes without masking host UI or gates."""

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
    # Card's later sandbox-readiness gate is covered by its own view/access
    # checks; older host references still used VFS readiness for this link.
    source = source.replace(
        'NavigationLink("Card Overwrite", destination: CardView())\n'
        '                            .disabled(!mgr.vfsready)',
        'NavigationLink("Card Overwrite", destination: CardView())\n'
        '                            .disabled(!mgr.sbxready)',
    )
    # Passcode can open to configure its separate file-access probe. Apply and
    # Restore remain gated inside PasscodeView by the selected capability.
    source = source.replace(
        'NavigationLink("Passcode Theme", destination: PasscodeView(access: .legacy(manager: mgr)))\n'
        '                            .disabled(!mgr.sbxready)',
        'NavigationLink("Passcode Theme", destination: PasscodeView(access: .legacy(manager: mgr)))',
    )
    return source.replace('LaraL10n.', 'EagleLocalization.')
