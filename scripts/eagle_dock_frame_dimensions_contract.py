"""Independent contract for the small, pure Dock frame dimension check."""

RULE = "width == expectedWidth && height() == expectedHeight()"
FORBIDDEN_DEPENDENCIES = (
    "laramgr", "EagleAccessManager", "LaraL10n", "UIKit", "SwiftUI",
    "UIImage", "CGImage", "URLSession", "FileManager",
)


def verify_dimensions_source(source):
    """Keep equality and short-circuit reads in a UI-independent Core function."""
    assert "nonisolated enum EagleDockGalleryFrameDimensions {" in source
    assert source.count("static func matches(") == 1
    assert not any(line.startswith("import ") for line in source.splitlines())
    assert all(name not in source for name in FORBIDDEN_DEPENDENCIES)

    start = source.index("static func matches(")
    opening = source.index("{", start)
    signature = source[start:opening]
    assert "width: Int?" in signature
    assert "height: @autoclosure () -> Int?" in signature
    assert "expectedWidth: Int" in signature
    assert "expectedHeight: @autoclosure () -> Int" in signature
    assert signature.rstrip().endswith(") -> Bool")
    closing = source.index("}", opening)
    assert source[opening + 1:closing].strip() == RULE, "Dock dimensions lost equality or lazy short circuit"
