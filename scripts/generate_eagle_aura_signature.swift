#!/usr/bin/env swift
// Original procedural Aura artwork; no external images, fonts or symbols.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum ArtworkError: Error { case arguments, render, encode, invalid(String) }
let width = 402, height = 132, frameCount = 48
let radius = 66.0, inset = 5.0
let straight = Double(width) - 2 * radius
let trackRadius = radius - inset
let perimeter = 2 * straight + 2 * Double.pi * trackRadius
let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let catalog = repository.appendingPathComponent("EagleSources/other/media.xcassets")
var verifyOnly = false
var output: URL?
var requestedFrame = 0
var args = Array(CommandLine.arguments.dropFirst())
while !args.isEmpty {
    switch args.removeFirst() {
    case "--verify-only": verifyOnly = true
    case "--output":
        guard !args.isEmpty else { throw ArtworkError.arguments }
        output = URL(fileURLWithPath: args.removeFirst())
    case "--frame":
        guard !args.isEmpty, let value = Int(args.removeFirst()), (0..<frameCount).contains(value)
            else { throw ArtworkError.arguments }
        requestedFrame = value
    default: throw ArtworkError.arguments
    }
}
let space = CGColorSpaceCreateDeviceRGB()
let bitmapInfo = CGBitmapInfo.byteOrder32Big.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue))

func clamp(_ value: Double, _ lower: Double = 0, _ upper: Double = 1) -> Double {
    min(upper, max(lower, value))
}
func frameName(_ index: Int) -> String {
    index == 0 ? "EagleAuraSignature" : String(format: "EagleAuraSignature%02d", index)
}
func frameURL(_ index: Int) -> URL {
    let name = frameName(index)
    return catalog.appendingPathComponent("\(name).imageset/\(name)@3x.png")
}

// Arc length advances uniformly along the inset capsule: top straight, right
// semicircle, bottom straight, left semicircle. The same arc coordinate also
// drives a diffuse inner bloom so the highlights travel rather than blink.
func arcCoordinate(_ x: Double, _ y: Double) -> Double {
    if x >= radius && x <= Double(width) - radius {
        return y < radius ? x - radius : straight + Double.pi * trackRadius + Double(width) - radius - x
    }
    if x > Double(width) - radius {
        let angle = atan2(y - radius, x - (Double(width) - radius))
        return straight + trackRadius * (angle + Double.pi / 2)
    }
    var angle = atan2(y - radius, x - radius)
    if angle < 0 { angle += 2 * Double.pi }
    return 2 * straight + Double.pi * trackRadius + trackRadius * (angle - Double.pi / 2)
}
func wrappedDelta(_ head: Double, _ arc: Double) -> Double {
    let value = head - arc
    return value - (value / perimeter).rounded() * perimeter
}
func trail(_ delta: Double, length: Double, lead: Double) -> Double {
    delta >= 0 ? exp(-delta / length) : exp(-0.5 * pow(delta / lead, 2))
}

func pixels(frame index: Int) -> Data {
    let phase = Double((index % frameCount + frameCount) % frameCount) / Double(frameCount)
    let angle = phase * 2 * Double.pi
    let firstHead = phase * perimeter
    let secondHead = (phase + 0.5) * perimeter
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0..<height {
        let py = Double(y) + 0.5
        for x in 0..<width {
            let px = Double(x) + 0.5
            let dx = max(radius - px, max(0, px - (Double(width) - radius)))
            let radial = hypot(dx, py - radius)
            let alpha = clamp(0.5 - (radial - radius))
            guard alpha > 0 else { continue }
            let arc = arcCoordinate(px, py)
            let d1 = wrappedDelta(firstHead, arc)
            let d2 = wrappedDelta(secondHead, arc)
            let t1 = trail(d1, length: 106, lead: 19)
            let t2 = trail(d2, length: 73, lead: 16)
            // Unequal highlights make every half-turn distinct. Both remain
            // achromatic; the brighter leading point is followed by a softer
            // silver point rather than Rainbow's rotating color spectrum.
            let movingTrail = max(t1, t2 * 0.74)
            let hotPoint = max(exp(-0.5 * pow(d1 / 15, 2)), 0.76 * exp(-0.5 * pow(d2 / 13, 2)))
            let distance = radial - trackRadius
            let broadBloom = exp(-0.5 * pow(distance / 15, 2))
            let neonEdge = exp(-0.5 * pow(distance / 3.4, 2))
            let neonCore = exp(-0.5 * pow(distance / 1.25, 2))
            // Visible graphite throughout the capsule, including its center.
            // This is a filled surface, never a white outline over a black hole.
            let fill = 0.235 + 0.10 * exp(-0.5 * pow((py - 51) / 47, 2))
                + 0.027 * cos(px / Double(width) * 2 * Double.pi - angle)
                + 0.018 * sin(px / Double(width) * Double.pi + angle)
            let glow = 0.13 * broadBloom * movingTrail
                + 0.46 * neonEdge * movingTrail
                + 0.36 * neonCore * hotPoint
            let value = clamp(fill + glow)
            let shade = UInt8((value * alpha * 255).rounded())
            let offset = (y * width + x) * 4
            bytes[offset] = shade
            bytes[offset + 1] = shade
            bytes[offset + 2] = shade
            bytes[offset + 3] = UInt8((alpha * 255).rounded())
        }
    }
    return Data(bytes)
}
func png(_ data: Data) throws -> Data {
    guard let provider = CGDataProvider(data: data as CFData),
        let image = CGImage(width: width, height: height, bitsPerComponent: 8,
            bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: bitmapInfo,
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw ArtworkError.render }
    let encoded = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(encoded, UTType.png.identifier as CFString, 1, nil)
        else { throw ArtworkError.encode }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw ArtworkError.encode }
    return encoded as Data
}
func decoded(_ data: Data) throws -> Data {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) == 1,
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width == width, image.height == height,
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: space, bitmapInfo: bitmapInfo.rawValue), let storage = context.data
        else { throw ArtworkError.invalid("Expected one 402x132 PNG") }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return Data(bytes: storage, count: width * height * 4)
}
func verifyFrame(_ pngData: Data, index: Int) throws -> Data {
    let data = try decoded(pngData)
    let bytes = [UInt8](data)
    var opaque = 0, bright = 0
    for y in 0..<height {
        for x in 0..<width {
            let p = (y * width + x) * 4
            let a = bytes[p + 3]
            guard bytes[p] == bytes[p + 1], bytes[p + 1] == bytes[p + 2]
                else { throw ArtworkError.invalid("Frame \(index): colored pixel") }
            let dx = max(66 - (Double(x) + 0.5), max(0, (Double(x) + 0.5) - 336))
            let distance = hypot(dx, Double(y) + 0.5 - 66)
            if distance < 65 && a != 255 { throw ArtworkError.invalid("Frame \(index): interior alpha hole") }
            if distance > 67 && a != 0 { throw ArtworkError.invalid("Frame \(index): exterior drawing") }
            if a == 255 { opaque += 1; if bytes[p] >= 220 { bright += 1 } }
        }
    }
    let center = (66 * width + 201) * 4
    guard opaque > 48_000, bright > 40, bytes[center] >= 51, bytes[center + 3] == 255
        else { throw ArtworkError.invalid("Frame \(index): missing filled body, visible center or neon") }
    guard pngData.count < 64 * 1024 else { throw ArtworkError.invalid("Frame \(index): oversized PNG") }
    return data
}
func catalogJSON(name: String) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "images": [["idiom": "universal", "scale": "1x"],
                   ["idiom": "universal", "scale": "2x"],
                   ["idiom": "universal", "scale": "3x", "filename": "\(name)@3x.png"]],
        "info": ["author": "xcode", "version": 1],
        "properties": ["template-rendering-intent": "original"]
    ], options: [.prettyPrinted, .sortedKeys])
}
func difference(_ a: Data, _ b: Data) -> Double {
    let aa = [UInt8](a), bb = [UInt8](b)
    var total = 0.0, count = 0
    for pixel in 0..<(width * height) where aa[pixel * 4 + 3] == 255 && bb[pixel * 4 + 3] == 255 {
        total += Double(abs(Int(aa[pixel * 4]) - Int(bb[pixel * 4])))
        count += 1
    }
    return total / Double(count)
}

if let output {
    if !verifyOnly {
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png(pixels(frame: requestedFrame)).write(to: output, options: .atomic)
    }
    _ = try verifyFrame(Data(contentsOf: output), index: requestedFrame)
    print("PASS: frame \(requestedFrame), original filled grayscale neon capsule, 402x132 @3x")
    print(output.path)
} else {
    var encodedFrames: [Data] = [], rawFrames: [Data] = []
    for index in 0..<frameCount {
        let url = frameURL(index)
        if !verifyOnly {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png(pixels(frame: index)).write(to: url, options: .atomic)
            try catalogJSON(name: frameName(index)).write(to: url.deletingLastPathComponent().appendingPathComponent("Contents.json"), options: .atomic)
        }
        let encoded = try Data(contentsOf: url)
        encodedFrames.append(encoded)
        rawFrames.append(try verifyFrame(encoded, index: index))
    }
    guard Set(encodedFrames).count == frameCount else { throw ArtworkError.invalid("Duplicate animation frames") }
    let total = encodedFrames.reduce(0) { $0 + $1.count }
    guard total < 2_000_000 else { throw ArtworkError.invalid("Frame package exceeds 2 MB") }
    var changes: [Double] = []
    for index in 0..<frameCount { changes.append(difference(rawFrames[index], rawFrames[(index + 1) % frameCount])) }
    let seam = changes.last!, otherMaximum = changes.dropLast().max()!
    guard seam <= otherMaximum * 1.05 + 0.01, changes.min()! > 0,
          try png(pixels(frame: frameCount)) == encodedFrames[0]
        else { throw ArtworkError.invalid("Discontinuous or stationary loop") }
    print("PASS: 48 distinct original 402x132 @3x grayscale neon frames; filled visible centers, opaque capsule interiors, transparent exteriors")
    print(String(format: "PASS: 30 fps / 1.6s loop; frame47->0 mean change %.4f vs other maximum %.4f; %d PNG bytes / 10188288 decoded RGBA bytes", seam, otherMaximum, total))
    print("Frame zero: \(frameURL(0).path)")
}
