import AVFoundation
import Foundation
import UIKit

nonisolated enum AnimatedWallpaperBuilder {
    static let maximumDuration = 12.0
    static let maximumFrames = 300

    struct BuildResult: Sendable {
        let workingRoot: URL
        let descriptorURL: URL
    }

    @MainActor static func recommendedPixelSize() -> CGSize {
        let native = UIScreen.main.nativeBounds.size
        let shortEdge = min(native.width, native.height)
        let longEdge = max(native.width, native.height)
        let targetShort = min(shortEdge, 1080)
        let scale = targetShort / shortEdge
        return CGSize(width: targetShort, height: floor(longEdge * scale))
    }

    static func build(
        video: URL,
        autoReverses: Bool,
        targetSize: CGSize,
        isCancelled: @escaping @Sendable () -> Bool,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> BuildResult {
        let fm = FileManager.default
        let workingRoot = fm.temporaryDirectory.appendingPathComponent("EaglePoster-\(UUID().uuidString)", isDirectory: true)
        let descriptorURL = workingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: descriptorURL, withIntermediateDirectories: true)

        do {
            let identifier = Int.random(in: 10_000...99_999)
            let wallpaperName = "9183.Custom-810w-1080h@2x~ipad.wallpaper"
            let contents = descriptorURL.appendingPathComponent("versions/1/contents", isDirectory: true)
            let wallpaper = contents.appendingPathComponent(wallpaperName, isDirectory: true)
            let backgroundName = "9183.Custom_Background-810w-1080h@2x~ipad.ca"
            let floatingName = "9183.Custom_Floating-810w-1080h@2x~ipad.ca"
            let background = wallpaper.appendingPathComponent(backgroundName, isDirectory: true)
            let floating = wallpaper.appendingPathComponent(floatingName, isDirectory: true)
            let assets = background.appendingPathComponent("assets", isDirectory: true)
            try fm.createDirectory(at: assets, withIntermediateDirectories: true)
            try fm.createDirectory(at: floating, withIntermediateDirectories: true)

            try Data("\(identifier)".utf8).write(to: descriptorURL.appendingPathComponent("com.apple.posterkit.provider.descriptor.identifier"))
            try Data("PRPosterRoleLockScreen".utf8).write(to: descriptorURL.appendingPathComponent("com.apple.posterkit.role.identifier"))
            guard let providerInfo = Data(base64Encoded: providerInfoBase64) else {
                throw AnimatedWallpaperError.installationFailed
            }
            try providerInfo.write(to: descriptorURL.appendingPathComponent("providerInfo.plist"))

            let userInfo: [String: Any] = [
                "posterEnvironmentOverrides": Data("{}".utf8),
                "wallpaperRepresentingFileName": wallpaperName,
                "wallpaperRepresentingIdentifier": identifier
            ]
            try plistData(userInfo).write(to: contents.appendingPathComponent("com.apple.posterkit.provider.contents.userInfo"))

            let wallpaperPlist: [String: Any] = [
                "appearanceAware": true,
                "assets": [
                    "lockAndHome": [
                        "default": [
                            "backgroundAnimationFileName": backgroundName,
                            "floatingAnimationFileNameKey": floatingName,
                            "identifier": identifier,
                            "name": "Lavender",
                            "type": "LayeredAnimation"
                        ]
                    ]
                ],
                "contentVersion": 2.01,
                "family": "Marble",
                "identifier": identifier,
                "logicalScreenClass": "810w-1080h@2x~ipad",
                "name": "Lavender",
                "preferredProminentColor": ["dark": "#000000", "default": "#FFFFFF"],
                "version": 1
            ]
            try plistData(wallpaperPlist).write(to: wallpaper.appendingPathComponent("Wallpaper.plist"))

            let width = max(1, Int(targetSize.width.rounded()))
            let height = max(1, Int(targetSize.height.rounded()))
            try emptyFloatingCAML(width: width, height: height).data(using: .utf8)!.write(to: floating.appendingPathComponent("main.caml"))
            try indexXML(width: width, height: height).data(using: .utf8)!.write(to: floating.appendingPathComponent("index.xml"))

            progress(0.03, EagleLocalization.text(en: "Reading video", es: "Leyendo el video"))
            let asset = AVURLAsset(url: video)
            let durationTime = try await asset.load(.duration)
            let duration = CMTimeGetSeconds(durationTime)
            guard duration.isFinite, duration > 0 else { throw AnimatedWallpaperError.invalidVideo }
            guard duration <= maximumDuration else { throw AnimatedWallpaperError.videoTooLong }
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw AnimatedWallpaperError.invalidVideo
            }

            let nominalFrameRate = try await track.load(.nominalFrameRate)
            let sourceFPS = nominalFrameRate > 0 ? Double(nominalFrameRate) : 30
            let requestedFPS = min(30, max(15, sourceFPS))
            let frameCount = min(maximumFrames, max(2, Int(floor(duration * requestedFPS))))
            let effectiveFPS = Double(frameCount) / duration
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: targetSize.width * 1.15, height: targetSize.height * 1.15)

            var frameValues = ""
            for index in 0..<frameCount {
                if isCancelled() { throw AnimatedWallpaperError.cancelled }
                try autoreleasepool {
                    let seconds = min(duration - 0.001, Double(index) / effectiveFPS)
                    let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
                    let cgImage = try generator.copyCGImage(at: time, actualTime: nil)
                    guard let data = jpegAspectFill(cgImage, size: targetSize) else {
                        throw AnimatedWallpaperError.noFrames
                    }
                    try data.write(to: assets.appendingPathComponent("\(index).jpg"))
                    frameValues += "\t\t\t<CGImage src=\"assets/\(index).jpg\"/>\n"
                }
                progress(
                    Double(index + 1) / Double(frameCount),
                    EagleLocalization.text(
                        en: "Processing frame \(index + 1) of \(frameCount)",
                        es: "Procesando cuadro \(index + 1) de \(frameCount)"
                    )
                )
            }

            guard !frameValues.isEmpty else { throw AnimatedWallpaperError.noFrames }
            let animationDuration = Double(frameCount) / effectiveFPS
            let main = animatedCAML(
                width: width,
                height: height,
                duration: animationDuration,
                autoReverses: autoReverses,
                values: frameValues
            )
            try main.data(using: .utf8)!.write(to: background.appendingPathComponent("main.caml"))
            try indexXML(width: width, height: height).data(using: .utf8)!.write(to: background.appendingPathComponent("index.xml"))

            return BuildResult(workingRoot: workingRoot, descriptorURL: descriptorURL)
        } catch {
            try? fm.removeItem(at: workingRoot)
            throw error
        }
    }

    static func build(
        stillImage: UIImage,
        floatingImage: UIImage? = nil,
        name: String,
        targetSize: CGSize
    ) throws -> BuildResult {
        let fm = FileManager.default
        let workingRoot = fm.temporaryDirectory.appendingPathComponent("EagleStill-\(UUID().uuidString)", isDirectory: true)
        let descriptorURL = workingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: descriptorURL, withIntermediateDirectories: true)

        do {
            let identifier = Int.random(in: 100_000...999_999)
            let wallpaperName = "9183.Eagle-810w-1080h@2x~ipad.wallpaper"
            let contents = descriptorURL.appendingPathComponent("versions/1/contents", isDirectory: true)
            let wallpaper = contents.appendingPathComponent(wallpaperName, isDirectory: true)
            let backgroundName = "9183.Eagle_Background-810w-1080h@2x~ipad.ca"
            let floatingName = "9183.Eagle_Floating-810w-1080h@2x~ipad.ca"
            let background = wallpaper.appendingPathComponent(backgroundName, isDirectory: true)
            let floating = wallpaper.appendingPathComponent(floatingName, isDirectory: true)
            let assets = background.appendingPathComponent("assets", isDirectory: true)
            let floatingAssets = floating.appendingPathComponent("assets", isDirectory: true)
            try fm.createDirectory(at: assets, withIntermediateDirectories: true)
            try fm.createDirectory(at: floating, withIntermediateDirectories: true)

            try Data("\(identifier)".utf8).write(to: descriptorURL.appendingPathComponent("com.apple.posterkit.provider.descriptor.identifier"))
            try Data("PRPosterRoleLockScreen".utf8).write(to: descriptorURL.appendingPathComponent("com.apple.posterkit.role.identifier"))
            guard let providerInfo = Data(base64Encoded: providerInfoBase64) else {
                throw AnimatedWallpaperError.installationFailed
            }
            try providerInfo.write(to: descriptorURL.appendingPathComponent("providerInfo.plist"))

            let userInfo: [String: Any] = [
                "posterEnvironmentOverrides": Data("{}".utf8),
                "wallpaperRepresentingFileName": wallpaperName,
                "wallpaperRepresentingIdentifier": identifier
            ]
            try plistData(userInfo).write(to: contents.appendingPathComponent("com.apple.posterkit.provider.contents.userInfo"))

            let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Eagle Composer" : name
            let wallpaperPlist: [String: Any] = [
                "appearanceAware": true,
                "assets": [
                    "lockAndHome": [
                        "default": [
                            "backgroundAnimationFileName": backgroundName,
                            "floatingAnimationFileNameKey": floatingName,
                            "identifier": identifier,
                            "name": displayName,
                            "type": "LayeredAnimation"
                        ]
                    ]
                ],
                "contentVersion": 2.01,
                "family": "Eagle",
                "identifier": identifier,
                "logicalScreenClass": "810w-1080h@2x~ipad",
                "name": displayName,
                "preferredProminentColor": ["dark": "#000000", "default": "#FFFFFF"],
                "version": 1
            ]
            try plistData(wallpaperPlist).write(to: wallpaper.appendingPathComponent("Wallpaper.plist"))

            let width = max(1, Int(targetSize.width.rounded()))
            let height = max(1, Int(targetSize.height.rounded()))
            if let floatingImage,
               let subject = pngAspectFill(floatingImage, size: targetSize) {
                try fm.createDirectory(at: floatingAssets, withIntermediateDirectories: true)
                try subject.write(to: floatingAssets.appendingPathComponent("subject.png"))
                try depthFloatingCAML(width: width, height: height)
                    .data(using: .utf8)!
                    .write(to: floating.appendingPathComponent("main.caml"))
            } else {
                try emptyFloatingCAML(width: width, height: height)
                    .data(using: .utf8)!
                    .write(to: floating.appendingPathComponent("main.caml"))
            }
            try indexXML(width: width, height: height).data(using: .utf8)!.write(to: floating.appendingPathComponent("index.xml"))

            guard let cgImage = stillImage.cgImage,
                  let frame = jpegAspectFill(cgImage, size: targetSize) else {
                throw AnimatedWallpaperError.noFrames
            }
            try frame.write(to: assets.appendingPathComponent("0.jpg"))
            try frame.write(to: assets.appendingPathComponent("1.jpg"))
            let values = "\t\t\t<CGImage src=\"assets/0.jpg\"/>\n\t\t\t<CGImage src=\"assets/1.jpg\"/>\n"
            let main = animatedCAML(
                width: width,
                height: height,
                duration: 8,
                autoReverses: false,
                values: values
            )
            try main.data(using: .utf8)!.write(to: background.appendingPathComponent("main.caml"))
            try indexXML(width: width, height: height).data(using: .utf8)!.write(to: background.appendingPathComponent("index.xml"))

            return BuildResult(workingRoot: workingRoot, descriptorURL: descriptorURL)
        } catch {
            try? fm.removeItem(at: workingRoot)
            throw error
        }
    }

    private static func plistData(_ object: Any) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
    }

    private static func jpegAspectFill(_ image: CGImage, size: CGSize) -> Data? {
        let renderer = UIGraphicsImageRenderer(size: size)
        let rendered = renderer.image { _ in
            let source = UIImage(cgImage: image)
            let sourceSize = source.size
            let scale = max(size.width / sourceSize.width, size.height / sourceSize.height)
            let drawSize = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
            let origin = CGPoint(x: (size.width - drawSize.width) / 2, y: (size.height - drawSize.height) / 2)
            source.draw(in: CGRect(origin: origin, size: drawSize))
        }
        return rendered.jpegData(compressionQuality: 0.72)
    }

    private static func pngAspectFill(_ image: UIImage, size: CGSize) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let sourceSize = image.size
            guard sourceSize.width > 0, sourceSize.height > 0 else { return }
            let scale = max(size.width / sourceSize.width, size.height / sourceSize.height)
            let drawSize = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
            let origin = CGPoint(
                x: (size.width - drawSize.width) / 2,
                y: (size.height - drawSize.height) / 2
            )
            image.draw(in: CGRect(origin: origin, size: drawSize))
        }
        return rendered.pngData()
    }

    private static func indexXML(width: Int, height: Int) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>assetManifest</key><string>assetManifest.caml</string>
            <key>documentHeight</key><real>\(height)</real>
            <key>documentResizesToView</key><true/>
            <key>documentWidth</key><real>\(width)</real>
            <key>dynamicGuidesEnabled</key><true/>
            <key>geometryFlipped</key><false/>
            <key>guidesEnabled</key><true/>
            <key>interactiveMouseEventsEnabled</key><true/>
            <key>interactiveShowsCursor</key><true/>
            <key>interactiveTouchEventsEnabled</key><false/>
            <key>loopEnd</key><real>0.0</real>
            <key>loopStart</key><real>0.0</real>
            <key>loopingEnabled</key><false/>
            <key>multitouchDisablesMouse</key><false/>
            <key>multitouchEnabled</key><false/>
            <key>presentationMouseEventsEnabled</key><true/>
            <key>presentationShowsCursor</key><true/>
            <key>presentationTouchEventsEnabled</key><false/>
            <key>rootDocument</key><string>main.caml</string>
            <key>savesWindowFrame</key><false/>
            <key>scalesToFitInPlayer</key><true/>
            <key>showsTouches</key><true/>
            <key>snappingEnabled</key><true/>
            <key>timelineMarkers</key><string>[(null)]</string>
            <key>touchesColor</key><string>1 1 0 0.8</string>
            <key>unitsInPixelsInPlayer</key><true/>
        </dict>
        </plist>
        """
    }

    private static func emptyFloatingCAML(width: Int, height: Int) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <caml xmlns="http://www.apple.com/CoreAnimation/1.0">
          <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" hidden="0" name="_BACKGROUND" position="\(width / 2) \(height / 2)">
            <sublayers>
              <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" anchorPoint="0 0" bounds="0 0 0 0" contentsFormat="RGBA8" cornerCurve="circular" name="_CENTER_BACKGROUND" position="\(width / 2) \(height / 2)"/>
            </sublayers>
            \(stateMarkup)
          </CALayer>
        </caml>
        """
    }

    private static func depthFloatingCAML(width: Int, height: Int) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <caml xmlns="http://www.apple.com/CoreAnimation/1.0">
          <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" hidden="0" name="_FLOATING" position="\(width / 2) \(height / 2)">
            <sublayers>
              <CATransformLayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" name="Eagle Depth" position="\(width / 2) \(height / 2)">
                <sublayers>
                  <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" name="Eagle Subject" position="\(width / 2) \(height / 2)">
                    <contents type="CGImage" src="assets/subject.png"/>
                  </CALayer>
                </sublayers>
              </CATransformLayer>
            </sublayers>
            \(stateMarkup)
          </CALayer>
        </caml>
        """
    }

    private static func animatedCAML(width: Int, height: Int, duration: Double, autoReverses: Bool, values: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <caml xmlns="http://www.apple.com/CoreAnimation/1.0">
          <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" hidden="0" name="_FLOATING" position="\(width / 2) \(height / 2)">
            <sublayers>
              <CATransformLayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" allowsHitTesting="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" name="Eagle Motion" position="\(width / 2) \(height / 2)">
                <sublayers>
                  <CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" name="Eagle Video" position="\(width / 2) \(height / 2)">
                    <contents type="CGImage" src="assets/0.jpg"/>
                    <animations>
                      <animation type="CAKeyframeAnimation" calculationMode="linear" keyPath="contents" beginTime="1e-100" duration="\(duration)" removedOnCompletion="0" repeatCount="inf" repeatDuration="0" speed="1" timeOffset="0" autoreverses="\(autoReverses ? 1 : 0)">
                        <values>
        \(values)                        </values>
                      </animation>
                    </animations>
                  </CALayer>
                </sublayers>
              </CATransformLayer>
            </sublayers>
            \(stateMarkup)
          </CALayer>
        </caml>
        """
    }

    private static let stateMarkup = """
    <states>
      <LKState name="Locked"><elements/></LKState>
      <LKState name="Unlock"><elements/></LKState>
      <LKState name="Sleep"><elements/></LKState>
    </states>
    <stateTransitions>
      <LKStateTransition fromState="*" toState="Unlock"><elements/></LKStateTransition>
      <LKStateTransition fromState="Unlock" toState="*"><elements/></LKStateTransition>
      <LKStateTransition fromState="*" toState="Locked"><elements/></LKStateTransition>
      <LKStateTransition fromState="Locked" toState="*"><elements/></LKStateTransition>
      <LKStateTransition fromState="*" toState="Sleep"><elements/></LKStateTransition>
      <LKStateTransition fromState="Sleep" toState="*"><elements/></LKStateTransition>
    </stateTransitions>
    """

    private static let providerInfoBase64 = "YnBsaXN0MDDUAQIDBAUGBwpYJHZlcnNpb25ZJGFyY2hpdmVyVCR0b3BYJG9iamVjdHMSAAGGoF8QD05TS2V5ZWRBcmNoaXZlctEICVRyb290gAGmCwwVFhogVSRudWxs0w0ODxASFFdOUy5rZXlzWk5TLm9iamVjdHNWJGNsYXNzoRGAAqETgAOABV8QHGtDb25maWd1cmF0aW9uTGFzdFVzZURhdGVLZXnSFw8YGVdOUy50aW1lI0HGwARI1HUUgATSGxwdHlokY2xhc3NuYW1lWCRjbGFzc2VzVk5TRGF0ZaIdH1hOU09iamVjdNIbHCEiXxATTlNNdXRhYmxlRGljdGlvbmFyeaMjJB9fEBNOU011dGFibGVEaWN0aW9uYXJ5XE5TRGljdGlvbmFyeQAIABEAGgAkACkAMgA3AEkATABRAFMAWgBgAGcAbwB6AIEAgwCFAIcAiQCLAKoArwC3AMAAwgDHANIA2wDiAOUA7gDzAQkBDQEjAAAAAAAAAgEAAAAAAAAAJQAAAAAAAAAAAAAAAAAAATA="
}
