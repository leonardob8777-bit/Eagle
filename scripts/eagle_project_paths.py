"""Paths to the working tree's Eagle application sources."""

APP_SOURCE_DIRECTORY = "EagleSources"


def app_source_path(relative: str) -> str:
    """Prefix a path inside the current application source directory."""
    return f"{APP_SOURCE_DIRECTORY}/{relative}"
