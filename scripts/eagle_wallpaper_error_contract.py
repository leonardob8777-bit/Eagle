"""Current-source contract for the errors shown by Eagle's wallpaper builder."""
import re


ERROR_CASES = (
    "invalidVideo", "videoTooLong", "cancelled", "noFrames",
    "posterBoardNotFound", "posterBoardUnavailable", "installationFailed",
    "invalidDescriptor", "descriptorAlreadyExists",
)


def verify_error_source(source):
    """Require localized error coverage and truthful uncertain-installation copy."""
    assert source.count("nonisolated enum AnimatedWallpaperError: LocalizedError {") == 1
    assert source.count("var errorDescription: String? {") == 1
    assert source.count("switch self {") == 1

    declared = tuple(re.findall(r"^    case (\w+)$", source, re.MULTILINE))
    branches = tuple(re.findall(r"^        case \.(\w+):$", source, re.MULTILINE))
    assert declared == ERROR_CASES, "Wallpaper error cases were added, removed or reordered"
    assert branches == ERROR_CASES, "Each wallpaper error needs its own localized branch"

    localized = re.findall(
        r'^        case \.(\w+):\s*return EagleLocalization\.text\(en: "([^"]+)", es: "([^"]+)"\)',
        source, re.MULTILINE,
    )
    assert tuple(case for case, _, _ in localized) == ERROR_CASES, (
        "Every wallpaper error must return nonempty English and Spanish text"
    )
    messages = {case: (en, es) for case, en, es in localized}
    en, es = messages["installationFailed"]
    assert "could not confirm whether" in en.lower() and "check" in en.lower(), (
        "An uncertain installation must not claim that the system was unchanged"
    )
    assert "no pudo confirmar si" in es.lower() and "antes de" in es.lower(), (
        "Spanish uncertain-installation copy must acknowledge uncertainty and advise a check"
    )
