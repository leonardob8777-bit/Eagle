"""Current Eagle wallpaper-builder invariants used beside its simulator fixture.

These checks protect paths that cannot be exercised on a host without a real
PosterBoard import. They intentionally inspect the current implementation,
not a frozen source file from another application.
"""
import base64
import binascii
import hashlib
import re


def require(condition, message):
    if not condition:
        raise AssertionError(message)


def section(source, begin, end):
    require(source.count(begin) == 1 and source.count(end) == 1,
            f"Expected one builder boundary: {begin} / {end}")
    start = source.index(begin)
    finish = source.index(end)
    require(start < finish, f"Reordered builder boundaries: {begin} / {end}")
    return source[start:finish]


def ordered(source, *parts):
    position = 0
    for part in parts:
        offset = source.find(part, position)
        require(offset >= 0, f"Missing or reordered builder operation: {part}")
        position = offset + len(part)


def verify_build_route(route, *, kind):
    preserving = ", preserving: video" if kind == "poster" else ""
    ordered(route,
            f"EagleWallpaperBuildDrafts.pruneOrphans(in: fm.temporaryDirectory{preserving})",
            f"EagleWallpaperBuildDrafts.newDirectory(in: fm.temporaryDirectory, kind: .{kind})",
            "let descriptorURL = workingRoot.appendingPathComponent(UUID().uuidString",
            "let identity = try EagleWallpaperBuildDrafts.createOwnedDirectory(at: workingRoot)",
            "do {", "try fm.createDirectory(at: descriptorURL, withIntermediateDirectories: false)",
            '"com.apple.posterkit.provider.descriptor.identifier"',
            '"com.apple.posterkit.role.identifier"',
            "Data(base64Encoded: providerInfoBase64)", '"providerInfo.plist"',
            '"com.apple.posterkit.provider.contents.userInfo"',
            '"Wallpaper.plist"',
            "return BuildResult(workingRoot: workingRoot, descriptorURL: descriptorURL, identity: identity)",
            "} catch {",
            "EagleWallpaperBuildDrafts.removeOwnedDirectory(at: workingRoot, identity: identity)",
            "throw error")
    for required in (
        '"PRPosterRoleLockScreen"', '"posterEnvironmentOverrides"',
        '"wallpaperRepresentingFileName"', '"wallpaperRepresentingIdentifier"',
        '"backgroundAnimationFileName"', '"floatingAnimationFileNameKey"',
        '"LayeredAnimation"', '"versions/1/contents"',
    ):
        require(required in route, f"Missing PosterBoard descriptor field: {required}")
    require("removeItem(at: workingRoot)" not in route,
            "Builder may not delete a draft root by pathname")


def verify_builder_source(source):
    """Check ownership, bounds, descriptor shape and 1x image rendering."""
    marker = "nonisolated enum AnimatedWallpaperBuilder {"
    require(source.count(marker) == 1, "Expected one Eagle wallpaper builder")
    builder = source[source.index(marker):]
    require("LaraL10n" not in builder, "Builder regained a Lara localization dependency")
    require(builder.count("static func build(") == 2, "Still and video build routes must remain")
    require("static let maximumDuration = 12.0" in builder and
            "static let maximumFrames = 300" in builder,
            "Video duration or frame budget changed")
    result = section(builder, "    struct BuildResult: Sendable {",
                     "    @MainActor static func recommendedPixelSize()")
    ordered(result, "let workingRoot: URL", "let descriptorURL: URL",
            "let identity: EagleWallpaperDraftIdentity", "func cleanup() -> Bool",
            "EagleWallpaperBuildDrafts.removeOwnedDirectory(at: workingRoot, identity: identity)")
    recommended = section(builder, "    @MainActor static func recommendedPixelSize()",
                          "    static func build(\n        video: URL,")
    ordered(recommended, "UIScreen.main.nativeBounds.size", "min(shortEdge, 1080)",
            "CGSize(width: targetShort, height: floor(longEdge * scale))")

    video = section(builder, "    static func build(\n        video: URL,",
                    "    static func build(\n        stillImage: UIImage,")
    still = section(builder, "    static func build(\n        stillImage: UIImage,",
                    "    private static func plistData(")
    verify_build_route(video, kind="poster")
    verify_build_route(still, kind="still")
    require(builder.count("EagleWallpaperBuildDrafts.pruneOrphans(in: fm.temporaryDirectory") == 2,
            "Both routes must prune only eligible old drafts")
    require(builder.count("EagleWallpaperBuildDrafts.createOwnedDirectory(at: workingRoot)") == 2,
            "Both routes must capture draft ownership")
    require(builder.count("EagleWallpaperBuildDrafts.removeOwnedDirectory(at: workingRoot, identity: identity)") == 3,
            "Cleanup and both failures must use the captured identity")

    ordered(video, "let duration = CMTimeGetSeconds(durationTime)",
            "guard duration.isFinite, duration > 0 else",
            "guard duration <= maximumDuration else",
            "asset.loadTracks(withMediaType: .video)",
            "let requestedFPS = min(30, max(15, sourceFPS))",
            "let frameCount = min(maximumFrames, max(2, Int(floor(duration * requestedFPS))))",
            "generator.appliesPreferredTrackTransform = true",
            "generator.maximumSize = CGSize(width: targetSize.width * 1.15, height: targetSize.height * 1.15)",
            "for index in 0..<frameCount", "if isCancelled() { throw AnimatedWallpaperError.cancelled }",
            "try autoreleasepool {", "jpegAspectFill(cgImage, size: targetSize)",
            'assets.appendingPathComponent("\\(index).jpg")',
            "guard !frameValues.isEmpty else", "let animationDuration = Double(frameCount) / effectiveFPS",
            "autoReverses: autoReverses", 'background.appendingPathComponent("main.caml")')
    ordered(still, "let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty",
            "if let floatingImage,", "pngAspectFill(floatingImage, size: targetSize)",
            'floatingAssets.appendingPathComponent("subject.png")',
            "depthFloatingCAML(width: width, height: height)",
            "} else {", "emptyFloatingCAML(width: width, height: height)",
            "guard let cgImage = stillImage.cgImage,", "jpegAspectFill(cgImage, size: targetSize)",
            'assets.appendingPathComponent("0.jpg")', 'assets.appendingPathComponent("1.jpg")',
            "autoReverses: false", 'background.appendingPathComponent("main.caml")')

    jpeg = section(builder, "    private static func jpegAspectFill(",
                   "    private static func pngAspectFill(")
    ordered(jpeg, "let format = UIGraphicsImageRendererFormat()", "format.scale = 1",
            "format.opaque = true", "UIGraphicsImageRenderer(size: size, format: format)",
            "let scale = max(size.width / sourceSize.width, size.height / sourceSize.height)",
            "source.draw(in:", "rendered.jpegData(compressionQuality: 0.72)")
    png = section(builder, "    private static func pngAspectFill(",
                  "    private static func indexXML(")
    ordered(png, "let format = UIGraphicsImageRendererFormat()", "format.scale = 1",
            "format.opaque = false", "UIGraphicsImageRenderer(size: size, format: format)",
            "rendered.pngData()")
    for required in ('<key>rootDocument</key><string>main.caml</string>',
                     'src="assets/subject.png"', 'repeatCount="inf"',
                     'autoreverses="\\(autoReverses ? 1 : 0)"'):
        require(required in builder, f"Missing descriptor animation element: {required}")
    # This archived PosterBoard object has no public schema. Pin its decoded
    # bytes, rather than freezing the whole Swift builder or a Lara git blob.
    payloads = re.findall(r'private static let providerInfoBase64 = "([^"]+)"', builder)
    require(len(payloads) == 1, "Expected one PosterBoard providerInfo payload")
    try:
        payload = base64.b64decode(payloads[0], validate=True)
    except (ValueError, binascii.Error) as error:
        raise AssertionError("Invalid PosterBoard providerInfo payload") from error
    require(hashlib.sha256(payload).hexdigest() ==
            "566cc9a4a7b35c38c241a144389527ec1dbad8faa3836feb55947cb09ebbb9e4",
            "Opaque PosterBoard providerInfo payload changed")
