import AVFoundation
import UIKit

@main struct Checks {
    @MainActor static func main() async throws {
        let defaults = UserDefaults.standard
        let previousLanguage = defaults.object(forKey: EagleLanguage.storageKey)
        defer {
            if let previousLanguage { defaults.set(previousLanguage, forKey: EagleLanguage.storageKey) }
            else { defaults.removeObject(forKey: EagleLanguage.storageKey) }
        }
        let errors: [AnimatedWallpaperError] = [
            .invalidVideo, .videoTooLong, .cancelled, .noFrames, .posterBoardNotFound,
            .posterBoardUnavailable, .installationFailed, .invalidDescriptor,
            .descriptorAlreadyExists,
        ]
        for language in [EagleLanguage.english, .spanish] {
            defaults.set(language.rawValue, forKey: EagleLanguage.storageKey)
            precondition(errors.allSatisfy { !($0.errorDescription ?? "").isEmpty })
            let failure = AnimatedWallpaperError.installationFailed.errorDescription ?? ""
            if language == .english {
                precondition(failure.contains("could not confirm whether") && failure.contains("Check"))
                precondition(!failure.contains("was not changed"))
            } else {
                precondition(failure.contains("no pudo confirmar si") && failure.contains("antes de"))
                precondition(!failure.contains("No se modificó"))
            }
        }
        defaults.set(EagleLanguage.english.rawValue, forKey: EagleLanguage.storageKey)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let drafts = root.appendingPathComponent("drafts")
        try FileManager.default.createDirectory(at: drafts, withIntermediateDirectories: false)
        let oldPoster = drafts.appendingPathComponent("EaglePoster-" + UUID().uuidString)
        let oldStill = drafts.appendingPathComponent(
            "EagleStill-" + UUID().uuidString + "-" + UUID().uuidString
        )
        let protected = drafts.appendingPathComponent("EaglePoster-" + UUID().uuidString)
        let current = EagleWallpaperBuildDrafts.newDirectory(in: drafts, kind: .poster)
        let unrelated = drafts.appendingPathComponent("EaglePoster-not-a-build")
        for directory in [oldPoster, oldStill, protected, current, unrelated] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        let selectedVideo = protected.appendingPathComponent("selected.mov")
        try Data([1]).write(to: selectedVideo)
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: false)
        let linked = drafts.appendingPathComponent("EagleStill-" + UUID().uuidString)
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: outside)
        precondition(EagleWallpaperBuildDrafts.pruneOrphans(in: drafts, preserving: selectedVideo) == 2)
        precondition(!FileManager.default.fileExists(atPath: oldPoster.path) &&
                     !FileManager.default.fileExists(atPath: oldStill.path))
        for directory in [protected, current, unrelated, linked, outside] {
            precondition(FileManager.default.fileExists(atPath: directory.path))
        }
        let size = CGSize(width: 64, height: 96)
        let sourceFormat = UIGraphicsImageRendererFormat()
        sourceFormat.scale = 1
        sourceFormat.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: sourceFormat).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let still = try AnimatedWallpaperBuilder.build(
            stillImage: image, floatingImage: image, name: "Fixture", targetSize: size
        )
        defer { _ = still.cleanup() }
        let files = FileManager.default.enumerator(at: still.descriptorURL, includingPropertiesForKeys: nil)!
            .allObjects.compactMap { $0 as? URL }
        precondition(files.contains { $0.lastPathComponent == "subject.png" })
        precondition(files.filter { $0.pathExtension == "jpg" }.count == 2)
        for frame in files.filter({ $0.pathExtension == "jpg" }) {
            let decoded = UIImage(contentsOfFile: frame.path)?.cgImage
            precondition(decoded?.width == 64 && decoded?.height == 96)
        }
        let plist = files.first { $0.lastPathComponent == "Wallpaper.plist" }!
        let metadata = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as! [String: Any]
        precondition(metadata["name"] as? String == "Fixture")
        precondition(files.filter { $0.lastPathComponent == "main.caml" }.count == 2)

        let video = root.appendingPathComponent("fixture.mov")
        let writer = try AVAssetWriter(outputURL: video, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64, AVVideoHeightKey: 96,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 96,
            ]
        )
        writer.add(input)
        precondition(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for index in 0..<5 {
            while !input.isReadyForMoreMediaData { await Task.yield() }
            var buffer: CVPixelBuffer?
            precondition(CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer) == kCVReturnSuccess)
            let pixel = buffer!
            CVPixelBufferLockBaseAddress(pixel, [])
            memset(CVPixelBufferGetBaseAddress(pixel), Int32(index * 30), CVPixelBufferGetDataSize(pixel))
            CVPixelBufferUnlockBaseAddress(pixel, [])
            precondition(adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(index), timescale: 15)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        precondition(writer.status == .completed)
        let animated = try await AnimatedWallpaperBuilder.build(
            video: video, autoReverses: true, targetSize: size, isCancelled: { false }, progress: { _, _ in }
        )
        defer { _ = animated.cleanup() }
        let animationFiles = FileManager.default.enumerator(
            at: animated.descriptorURL, includingPropertiesForKeys: nil
        )!.allObjects.compactMap { $0 as? URL }
        let videoFrames = animationFiles.filter { $0.pathExtension == "jpg" }
        precondition(videoFrames.count >= 2 && videoFrames.count <= AnimatedWallpaperBuilder.maximumFrames)
        for frame in animationFiles.filter({ $0.pathExtension == "jpg" }) {
            let decoded = UIImage(contentsOfFile: frame.path)?.cgImage
            precondition(decoded?.width == 64 && decoded?.height == 96)
        }
        let caml = animationFiles.filter { $0.lastPathComponent == "main.caml" }
        let contents = try caml.map { try String(contentsOf: $0, encoding: .utf8) }
        precondition(contents.contains { $0.contains("autoreverses=\"1\"") })
        precondition(contents.contains { $0.contains("repeatCount=\"inf\"") })
        for descriptor in [still.descriptorURL, animated.descriptorURL] {
            let identifierData = try Data(contentsOf: descriptor.appendingPathComponent(
                "com.apple.posterkit.provider.descriptor.identifier"
            ))
            let identifier = String(data: identifierData, encoding: .utf8)!
            let roleData = try Data(contentsOf: descriptor.appendingPathComponent(
                "com.apple.posterkit.role.identifier"
            ))
            precondition(String(data: roleData, encoding: .utf8) == "PRPosterRoleLockScreen")
            let providerInfo = try Data(contentsOf: descriptor.appendingPathComponent("providerInfo.plist"))
            precondition(providerInfo.count > 64)
            let descriptorContents = descriptor.appendingPathComponent("versions/1/contents")
            let userInfoData = try Data(contentsOf: descriptorContents.appendingPathComponent(
                "com.apple.posterkit.provider.contents.userInfo"
            ))
            let userInfo = try PropertyListSerialization.propertyList(
                from: userInfoData, format: nil
            ) as! [String: Any]
            precondition(String(describing: userInfo["wallpaperRepresentingIdentifier"]!) == identifier)
            let name = userInfo["wallpaperRepresentingFileName"] as! String
            let wallpaperData = try Data(contentsOf: descriptorContents.appendingPathComponent(name)
                .appendingPathComponent("Wallpaper.plist"))
            let wallpaper = try PropertyListSerialization.propertyList(
                from: wallpaperData, format: nil
            ) as! [String: Any]
            let assets = wallpaper["assets"] as! [String: Any]
            let lockAndHome = assets["lockAndHome"] as! [String: Any]
            let standard = lockAndHome["default"] as! [String: Any]
            precondition(standard["type"] as? String == "LayeredAnimation")
            precondition(standard["backgroundAnimationFileName"] is String)
            precondition(standard["floatingAnimationFileNameKey"] is String)
        }
        func workDirectories() throws -> Set<String> {
            Set(try FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory()).filter { $0.hasPrefix("EaglePoster-") })
        }
        let before = try workDirectories()
        do {
            _ = try await AnimatedWallpaperBuilder.build(
                video: video, autoReverses: false, targetSize: size, isCancelled: { true }, progress: { _, _ in }
            )
            fatalError("Accepted cancellation")
        } catch AnimatedWallpaperError.cancelled {}
        let after = try workDirectories()
        precondition(before == after)
        precondition(still.cleanup() && animated.cleanup())
        precondition(!FileManager.default.fileExists(atPath: still.workingRoot.path) &&
                     !FileManager.default.fileExists(atPath: animated.workingRoot.path))
        precondition(!still.cleanup() && !animated.cleanup())
        print("PASS: prior-session draft pruning, active source preservation, still/depth descriptor, video conversion and cancellation cleanup")
    }
}
