import CoreGraphics
import Foundation
import UIKit

@MainActor
enum EagleComposerPaletteExtractor {
    private struct Bucket {
        var count = 0
        var red = 0.0
        var green = 0.0
        var blue = 0.0

        var tone: CompleteStyleTone {
            let divisor = Double(max(count, 1))
            return CompleteStyleTone(
                red: red / divisor,
                green: green / divisor,
                blue: blue / divisor
            )
        }
    }

    static func palette(for image: CGImage) -> (tones: [CompleteStyleTone], matchedPack: CompleteStylePack)? {
        guard let sampled = sample(image) else { return nil }
        let tones = curatedTones(from: sampled)
        guard tones.count == 3 else { return nil }
        let match = CompleteStylePack.all.min { left, right in
            distance(tones, from: left.tones) < distance(tones, from: right.tones)
        } ?? CompleteStylePack.all[0]
        return (tones, match)
    }

    private static func sample(_ image: CGImage) -> [(tone: CompleteStyleTone, weight: Int)]? {
        let width = 48
        let height = 48
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var buckets: [Int: Bucket] = [:]
        for index in stride(from: 0, to: pixels.count, by: 4) {
            guard pixels[index + 3] > 180 else { continue }
            let red = Double(pixels[index]) / 255
            let green = Double(pixels[index + 1]) / 255
            let blue = Double(pixels[index + 2]) / 255
            let key = (Int(red * 7) << 8) | (Int(green * 7) << 4) | Int(blue * 7)
            var bucket = buckets[key] ?? Bucket()
            bucket.count += 1
            bucket.red += red
            bucket.green += green
            bucket.blue += blue
            buckets[key] = bucket
        }

        return buckets.values
            .sorted { score($0) > score($1) }
            .map { ($0.tone, $0.count) }
    }

    private static func curatedTones(
        from sampled: [(tone: CompleteStyleTone, weight: Int)]
    ) -> [CompleteStyleTone] {
        guard let first = sampled.first?.tone else { return [] }
        var selected = [first]
        for candidate in sampled.dropFirst() {
            guard selected.allSatisfy({ colorDistance($0, candidate.tone) > 0.18 }) else { continue }
            selected.append(candidate.tone)
            if selected.count == 3 { break }
        }
        while selected.count < 3 {
            let base = selected.last ?? first
            selected.append(shifted(base, amount: Double(selected.count) * 0.16))
        }

        selected.sort { luminance($0) < luminance($1) }
        return [
            adjusted(selected[0], saturation: 0.38, brightness: 0.30),
            adjusted(selected[1], saturation: 0.48, brightness: 0.68),
            adjusted(selected[2], saturation: 0.56, brightness: 0.92)
        ]
    }

    private static func score(_ bucket: Bucket) -> Double {
        let tone = bucket.tone
        let maximum = max(tone.red, tone.green, tone.blue)
        let minimum = min(tone.red, tone.green, tone.blue)
        let saturation = maximum == 0 ? 0 : (maximum - minimum) / maximum
        return Double(bucket.count) * (0.72 + saturation * 0.55)
    }

    private static func adjusted(
        _ tone: CompleteStyleTone,
        saturation minimumSaturation: CGFloat,
        brightness targetBrightness: CGFloat
    ) -> CompleteStyleTone {
        let color = UIColor(red: tone.red, green: tone.green, blue: tone.blue, alpha: 1)
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        let result = UIColor(
            hue: hue,
            saturation: max(saturation, minimumSaturation),
            brightness: targetBrightness,
            alpha: 1
        )
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        result.getRed(&red, green: &green, blue: &blue, alpha: nil)
        return CompleteStyleTone(red: red, green: green, blue: blue)
    }

    private static func shifted(_ tone: CompleteStyleTone, amount: Double) -> CompleteStyleTone {
        CompleteStyleTone(
            red: min(1, tone.red + amount * 0.45),
            green: min(1, tone.green + amount * 0.25),
            blue: min(1, tone.blue + amount * 0.55)
        )
    }

    private static func distance(_ tones: [CompleteStyleTone], from reference: [CompleteStyleTone]) -> Double {
        tones.reduce(0) { total, tone in
            total + (reference.map { colorDistance(tone, $0) }.min() ?? 1)
        }
    }

    private static func colorDistance(_ lhs: CompleteStyleTone, _ rhs: CompleteStyleTone) -> Double {
        let red = lhs.red - rhs.red
        let green = lhs.green - rhs.green
        let blue = lhs.blue - rhs.blue
        return sqrt(red * red + green * green + blue * blue)
    }

    private static func luminance(_ tone: CompleteStyleTone) -> Double {
        tone.red * 0.2126 + tone.green * 0.7152 + tone.blue * 0.0722
    }
}
