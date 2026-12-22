"""Review the migration gate's once-only bootstrap before historical comparisons."""
from verify_eagle_core_module_build import declaration


def runtime_startup(source):
    marker = "    init(scenephase: ScenePhase)"
    initializer = declaration(source, marker)
    guard = declaration(initializer, "        if !Self.didBootstrap")
    prefix = '''    init(scenephase: ScenePhase) {
        self.scenephase = scenephase
        // SwiftUI can recreate this value repeatedly. Swizzling and global
        // startup effects must execute once, after the migration gate.
'''
    binding = '''        _language = AppStorage(
            wrappedValue: EagleLanguage.resolve(defaults: .standard), EagleLanguage.storageKey
        )
'''
    assert initializer == prefix + guard + "\n" + binding + "    }"
    assert guard.startswith("        if !Self.didBootstrap {\n            Self.didBootstrap = true\n")
    assert guard.endswith("        }")
    body = guard.split("            Self.didBootstrap = true\n", 1)[1][:-len("        }")]
    body = "".join(line[4:] if line.strip() and line.startswith("    ") else line
                   for line in body.splitlines(keepends=True))
    language = "        EagleLanguage.migratePreference(defaults: .standard)\n"
    assert body.count(language) == 1
    assert "private static var didBootstrap = false" in source
    assert "@Environment(\\.scenePhase) private var appScenePhase" in source
    assert "WindowGroup { EagleIdentityStartupView(scenePhase: appScenePhase) }" in source
    assert "EagleRuntimeRoot(scenephase: scenePhase)" in source
    before = "        if UserDefaults.standard.bool(forKey: \"keepAlive\") {"
    assert body.count(before) == 1
    body = body.replace(before, "        if keepalive {", 1)
    # Only unwrap the reviewed startup owner. The old logger comparison still
    # checks the complete effect body against its historical reference.
    historical = "    init() {\n" + body.replace(language, language + binding, 1) + "    }"
    return language + binding, historical
