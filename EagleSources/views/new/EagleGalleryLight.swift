import Accelerate
import Combine
import SwiftUI

// What comes out from under the artwork on a gallery's stage: the artwork itself, larger and out of focus,
// pulled outwards, like the cracks of Eagle's icon but the other way round. It goes much further in some places
// than in others, so it never looks like a frame, and it has no edge. A Live style's is alive too: every frame
// gives its own light.

/// A place where the light goes further out, like a soft flame.
nonisolated struct EagleGalleryRay: Equatable, Sendable {
    /// Where it leaves the artwork: from its centre, 0, to its edges, 1.
    let x: CGFloat
    let y: CGFloat
    /// In points.
    let length: CGFloat
    let width: CGFloat
    /// How far it is dragged along the outline, clockwise, for each point that it goes out.
    let lean: CGFloat
}

extension EagleGalleryRay {
    /// The light of whatever is on the Island and on the Dock, in their galleries and in the person's own media.
    static let island = [
        EagleGalleryRay(x: 0.66, y: -1, length: 84, width: 36, lean: 0.75),
        EagleGalleryRay(x: -0.35, y: -1, length: 40, width: 28, lean: -0.5),
        EagleGalleryRay(x: -1, y: 0.1, length: 98, width: 30, lean: 0.25),
        EagleGalleryRay(x: -0.1, y: 1, length: 46, width: 32, lean: 0.5),
        EagleGalleryRay(x: 0.9, y: 0.8, length: 62, width: 30, lean: -0.5)
    ]

    static let dock = [
        EagleGalleryRay(x: 0.44, y: -1, length: 84, width: 42, lean: 0.9),
        EagleGalleryRay(x: -0.72, y: -1, length: 15, width: 38, lean: -0.5),
        EagleGalleryRay(x: -1, y: 0.4, length: 34, width: 26, lean: 0.2),
        EagleGalleryRay(x: -0.46, y: 1, length: 60, width: 40, lean: 0.8),
        EagleGalleryRay(x: 0.62, y: 1, length: 22, width: 36, lean: -0.6),
        EagleGalleryRay(x: 1, y: -0.3, length: 26, width: 22, lean: 0)
    ]
}

/// What gives the light, in points.
nonisolated struct EagleGalleryLightShape: Equatable, Sendable {
    let size: CGSize
    let corner: CGFloat
    let rays: [EagleGalleryRay]
    /// The part of the picture that is the shape itself, from 0 to 1.
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// How large the light is: 1 is all of it.
    var scale: CGFloat = 1
    /// The points there are to each side and over it. The light ends before: nothing may cut it in a straight line.
    var room = CGSize(width: 150, height: 150)

    /// The furthest that the light gets from the shape.
    var margin: CGFloat { 150 * scale }
    /// The shape with its light.
    var canvas: CGSize { CGSize(width: size.width + 2 * margin, height: size.height + 2 * margin) }
    /// How many points each pixel of it is: it is too soft to need them all, and it is drawn again with every frame.
    var grain: CGFloat { 2 }
}

/// The light of the artwork on the stage, drawn away from the main thread from each frame it is handed.
/// Only `EagleGalleryAura` observes it: the stage itself is not drawn again with every frame.
@MainActor
final class EagleGalleryLight: ObservableObject {
    fileprivate struct Picture {
        var image: CGImage?
        /// It goes on from the one before, as a Live style's do.
        var flows = false
    }

    @Published fileprivate private(set) var picture = Picture()
    private let drawing = Drawing()
    private var turn = 0
    private var last: (frame: CGImage?, moving: Bool, artwork: String)?

    /// Without a frame, while the artwork is on its way, there is no light: it is never just a colour.
    func show(_ frame: CGImage?, moving: Bool, of artwork: String, on shape: EagleGalleryLightShape) {
        last = (frame, moving, artwork)
        turn += 1
        let turn = turn, drawing = drawing
        Drawing.queue.async {
            let picture = drawing.next(frame, moving: moving, of: artwork, on: shape)
            DispatchQueue.main.async {
                if self.turn == turn { self.picture = picture }
            }
        }
    }

    /// The same light when the stage changes size, as it does when the iPhone is turned.
    fileprivate func fit(_ shape: EagleGalleryLightShape) {
        guard let last else { return }
        show(last.frame, moving: last.moving, of: last.artwork, on: shape)
    }

    /// Everything here happens on its queue, one frame after another.
    nonisolated private final class Drawing: @unchecked Sendable {
        static let queue = DispatchQueue(label: "eagle.gallery.light", qos: .userInitiated)
        private var painter: EagleGalleryLightPainter?
        private var artwork = ""
        private var lift: Float = 1
        /// For how long the artwork on the stage has been moving, and when it was last drawn.
        private var time: TimeInterval = 0
        private var drawn: TimeInterval = 0

        func next(_ frame: CGImage?, moving: Bool, of artwork: String, on shape: EagleGalleryLightShape) -> Picture {
            let painter = painter.flatMap { $0.shape == shape ? $0 : nil } ?? EagleGalleryLightPainter(shape)
            let now = ProcessInfo.processInfo.systemUptime, flows = (moving || time > 0) && artwork == self.artwork
            // A pause, like the one while it is being applied, does not count.
            time = flows ? time + min(now - drawn, 0.5) : 0
            // Until there is a frame, nothing has been drawn for the next one to go on from.
            (self.painter, self.artwork, drawn) = (painter, frame == nil ? "" : artwork, now)
            guard let frame, let art = painter.enlarged(frame) else { return Picture() }
            // Little by little: a frame that is darker than the rest must not flash. Sooner after a dark one,
            // or the colours of the next would be too bright to be its own.
            let wanted = painter.lift(for: art)
            lift = flows ? lift + (wanted - lift) / (wanted < lift ? 2 : 5) : wanted
            return Picture(image: painter.image(art, lift: lift, after: time), flows: flows)
        }
    }
}

/// Goes right behind the artwork, centred on it.
struct EagleGalleryAura: View {
    @ObservedObject var light: EagleGalleryLight
    let shape: EagleGalleryLightShape

    var body: some View {
        EagleGalleryLightLayer(picture: light.picture)
            .frame(width: shape.canvas.width, height: shape.canvas.height)
            .allowsHitTesting(false)
            .onChange(of: shape) { light.fit($0) }
            // It may have been drawn for another size while it was not on screen.
            .onAppear { light.fit(shape) }
    }
}

private struct EagleGalleryLightLayer: UIViewRepresentable {
    let picture: EagleGalleryLight.Picture

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let last = view.layer.contents as AnyObject?
        guard last !== picture.image else { return }
        view.layer.contents = picture.image
        view.layer.removeAnimation(forKey: "flow")
        guard picture.flows, let last else { return }
        // A Live style has a few frames a second: each light melts into the next one until it comes.
        let flow = CABasicAnimation(keyPath: "contents")
        flow.fromValue = last
        flow.duration = 1 / 6
        view.layer.add(flow, forKey: "flow")
    }
}

/// Draws the light of one shape.
nonisolated struct EagleGalleryLightPainter {
    let shape: EagleGalleryLightShape
    private let width: Int
    private let height: Int
    /// Where the artwork is less out of focus.
    private let near: CGImage?
    /// For each pixel, the nearest part of the outline, from 0 to `parts`, and how far it is, in points.
    private let nearest: [Float]
    private let away: [Float]
    /// For each part of the outline, the furthest that its light may go.
    private let limits: [Float]
    private static let parts = 512
    private static let ending = (0..<256).map { UInt8(Float(max($0 - 12, 0)) * 255 / 243) }

    init(_ shape: EagleGalleryLightShape) {
        let canvas = shape.canvas
        let width = max(1, Int((canvas.width / shape.grain).rounded()))
        let height = max(1, Int((canvas.height / shape.grain).rounded()))
        let near = Self.context(width, height, gray: true)
        var nearest = [Float](), distances = [Float]()
        nearest.reserveCapacity(width * height)
        distances.reserveCapacity(width * height)
        for row in 0..<height {
            for column in 0..<width {
                let (part, away) = Self.place(CGPoint(
                    x: ((CGFloat(column) + 0.5) / CGFloat(width) - 0.5) * canvas.width,
                    y: ((CGFloat(row) + 0.5) / CGFloat(height) - 0.5) * canvas.height
                ), around: shape)
                nearest.append(Float(part) * Float(Self.parts))
                distances.append(Float(away))
                Self.set(near, column, row, 1 - CGFloat(Self.smooth(Float(away / (70 * shape.scale)))))
            }
        }
        self.shape = shape
        (self.width, self.height) = (width, height)
        (self.near, self.nearest, self.away, self.limits) = (near?.makeImage(), nearest, distances, Self.limits(shape))
    }

    /// Straight up there is the room over it, straight to a side the room beside it, and more in between.
    private static func limits(_ shape: EagleGalleryLightShape) -> [Float] {
        let radius = shape.corner, arc = radius * .pi / 2
        let across = max(shape.size.width / 2 - radius, 0), down = max(shape.size.height / 2 - radius, 0)
        let whole = 4 * (across + arc + down)
        return (0..<parts).map { part in
            let along = (CGFloat(part) + 0.5) / CGFloat(parts) * whole, half = min(along, whole - along)
            // Where the outline faces: 0 is up and 90 degrees is to a side.
            let turned = min(max(half - across, 0), arc) + min(max(half - across - arc - 2 * down, 0), arc)
            let up = cos(turned / radius), side = sin(turned / radius)
            let top = up > 0.05 ? (shape.room.height + radius * (1 - up)) / up : shape.margin
            let beside = side > 0.05 ? (shape.room.width + radius * (1 - side)) / side : shape.margin
            return Float(min(top, beside, shape.margin))
        }
    }

    /// The part of the outline that is nearest to a point, from 0 to 1, clockwise from the middle of its top,
    /// and how far it is.
    private static func place(_ point: CGPoint, around shape: EagleGalleryLightShape) -> (part: CGFloat, away: CGFloat) {
        let radius = shape.corner, arc = radius * .pi / 2
        // Half of its straight stretches.
        let across = max(shape.size.width / 2 - radius, 0), down = max(shape.size.height / 2 - radius, 0)
        // The right half; the left one is the same the other way round.
        let x = abs(point.x), out = max(x - across, 0)
        let half: CGFloat, distance: CGFloat
        if out == 0 {
            half = point.y < 0 ? x : 2 * (across + arc + down) - x
            distance = abs(point.y) - down
        } else if abs(point.y) <= down {
            half = across + arc + down + point.y
            distance = out
        } else {
            let over = abs(point.y) - down, turned = atan2(out, over) * radius
            half = point.y < 0 ? across + turned : across + 2 * (arc + down) - turned
            distance = hypot(out, over)
        }
        let whole = 4 * (across + arc + down), along = point.x < 0 ? whole - half : half
        return (min(max(along / whole, 0), 0.99999), max(distance - radius, 0))
    }

    /// The artwork at almost twice its size on the stage. What shows of it all around is still the artwork.
    func enlarged(_ frame: CGImage) -> CGContext? {
        let size = shape.size, crop = shape.crop
        // Without its round corners: there may be nothing in them.
        let corner = shape.corner * 0.293
        let across = corner / size.width * crop.width, down = corner / size.height * crop.height
        guard let art = frame.cropping(to: CGRect(
            x: (crop.minX + across) * CGFloat(frame.width), y: (crop.minY + down) * CGFloat(frame.height),
            width: (crop.width - 2 * across) * CGFloat(frame.width),
            height: (crop.height - 2 * down) * CGFloat(frame.height)
        )) else { return nil }
        let scale = 1.8 * CGFloat(width) / shape.canvas.width
        let result = Self.context(
            max(1, Int((size.width - 2 * corner) * scale)), max(1, Int((size.height - 2 * corner) * scale))
        )
        result?.interpolationQuality = .high
        result?.draw(art, in: CGRect(x: 0, y: 0, width: result?.width ?? 0, height: result?.height ?? 0))
        return result
    }

    /// How much brighter its tones have to be: a dark artwork gives light too.
    func lift(for art: CGContext) -> Float {
        guard let pixels = art.data?.assumingMemoryBound(to: UInt8.self) else { return 1 }
        var sum: Float = 0, count: Float = 0
        for row in stride(from: 0, to: art.height, by: 4) {
            for column in stride(from: 0, to: art.width, by: 4) {
                let pixel = pixels + row * art.bytesPerRow + column * 4
                sum += Float(pixel[0]) * 0.3 + Float(pixel[1]) * 0.59 + Float(pixel[2]) * 0.11
                count += 255
            }
        }
        let average = min(max(sum / count, 0.01), 0.9)
        return min(max(log(1 - 0.35) / log(1 - average), 1), 4)
    }

    /// `time` is how long the artwork has been moving, in seconds.
    func image(_ enlarged: CGContext, lift: Float, after time: TimeInterval) -> CGImage? {
        guard let copy = enlarged.makeImage(), let near, let strength = strength(after: time),
              let art = Self.context(width, height), let result = Self.context(width, height) else { return nil }
        // Past its own edges it goes on as in a mirror.
        let left = (width - copy.width) / 2, bottom = (height - copy.height) / 2
        for row in -2...2 {
            for column in -1...1 {
                let turned = (x: column % 2 != 0, y: row % 2 != 0)
                art.saveGState()
                art.translateBy(
                    x: CGFloat(left + (column + (turned.x ? 1 : 0)) * copy.width),
                    y: CGFloat(bottom + (row + (turned.y ? 1 : 0)) * copy.height)
                )
                art.scaleBy(x: turned.x ? -1 : 1, y: turned.y ? -1 : 1)
                art.draw(copy, in: CGRect(x: 0, y: 0, width: copy.width, height: copy.height))
                art.restoreGState()
            }
        }
        // Drawn out from the centre, so that whatever is bright in it goes outwards like a ray.
        art.setAlpha(0.5)
        for scale in [1.06, 1.12, 1.25] as [CGFloat] {
            guard let drawn = art.makeImage() else { return nil }
            let across = CGFloat(width) * (scale - 1), down = CGFloat(height) * (scale - 1)
            art.draw(drawn, in: CGRect(
                x: -across / 2, y: -down / 2, width: CGFloat(width) + across, height: CGFloat(height) + down
            ))
        }
        // Next to the outline it can still be made out; further away it is all soft.
        Self.blur(art, kernel(11))
        guard let sharp = lit(art, lift) else { return nil }
        Self.blur(art, kernel(21))
        guard let soft = lit(art, lift) else { return nil }
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        result.clip(to: all, mask: strength)
        result.saveGState()
        result.clip(to: all, mask: soft.shown)
        result.draw(soft.colors, in: all)
        result.restoreGState()
        result.clip(to: all, mask: near)
        result.clear(all)
        result.clip(to: all, mask: sharp.shown)
        result.draw(sharp.colors, in: all)
        return result.makeImage()
    }

    /// The artwork as light: brighter, in stronger colours, and with next to nothing where it is black.
    private func lit(_ art: CGContext, _ lift: Float) -> (colors: CGImage, shown: CGImage)? {
        guard let colors = Self.context(width, height), let shown = Self.context(width, height, gray: true),
              let from = art.data, let to = colors.data, let gray = shown.data else { return nil }
        let rows = vImagePixelCount(height), columns = vImagePixelCount(width)
        var source = vImage_Buffer(data: from, height: rows, width: columns, rowBytes: art.bytesPerRow)
        var light = vImage_Buffer(data: to, height: rows, width: columns, rowBytes: colors.bytesPerRow)
        var alpha = vImage_Buffer(data: gray, height: rows, width: columns, rowBytes: shown.bytesPerRow)
        let flags = vImage_Flags(kvImageNoFlags)
        let raised = (0..<256).map { UInt8(255 * (1 - pow(1 - Float($0) / 255, lift))) }
        let same = (0..<256).map { UInt8($0) }
        _ = vImageTableLookUp_ARGB8888(&source, &light, raised, raised, raised, same, flags)
        let vivid: [Int16] = [342, -23, -23, 0, -45, 320, -45, 0, -9, -9, 356, 0, 0, 0, 0, 256]
        _ = vImageMatrixMultiply_ARGB8888(&light, &light, vivid, 256, nil, nil, flags)
        _ = vImageMatrixMultiply_ARGB8888ToPlanar8(&light, &alpha, [77, 151, 28, 0], 256, nil, 0, flags)
        let seen = (0..<256).map { UInt8(255 * (0.04 + 0.96 * Self.smooth(Float($0) / 255 / 0.45))) }
        _ = vImageTableLookUp_Planar8(&alpha, &alpha, seen, flags)
        guard let colorsImage = colors.makeImage(), let shownImage = shown.makeImage() else { return nil }
        return (colorsImage, shownImage)
    }

    /// How much there is of the light in each place. While the artwork moves its rays sway, each at its own pace.
    private func strength(after time: TimeInterval) -> CGImage? {
        guard let result = Self.context(width, height, gray: true),
              let pixels = result.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let count = Self.parts, scale = Float(shape.scale)
        let straight = 2 * (shape.size.width + shape.size.height) - 8 * shape.corner
        let outline = Float(straight + 2 * .pi * shape.corner)
        // How far it goes and how much it leans, all along the outline: a little everywhere, and then the rays.
        var reach = [Float](repeating: 12 * scale, count: count), lean = [Float](repeating: 0, count: count)
        for (index, ray) in shape.rays.enumerated() {
            let pace = 2 * Double.pi * time / (3.6 + 0.7 * Double(index))
            let start = CGPoint(x: ray.x * shape.size.width / 2, y: ray.y * shape.size.height / 2)
            let middle = Float(Self.place(start, around: shape).part) * outline + 12 * Float(sin(pace * 0.8))
            let length = Float(ray.length) * scale * (1 + 0.18 * Float(sin(pace)))
            for part in 0..<count {
                let apart = abs(remainder(Float(part) / Float(count) * outline - middle, outline))
                let share = exp(-pow(apart / (Float(ray.width) * scale), 2))
                reach[part] += length * share
                lean[part] += Float(ray.lean) * share
            }
        }
        // Where there is little room it is all smaller, but the long ones are still longer than the rest.
        for part in 0..<count { reach[part] /= pow(1 + pow(reach[part] / limits[part], 3), 1 / 3) }
        let bytes = result.bytesPerRow, columns = width, step = Float(count) / outline
        nearest.withUnsafeBufferPointer { nearest in
            away.withUnsafeBufferPointer { away in
                for index in 0..<nearest.count {
                    let from = nearest[index], distance = away[index]
                    var part = Int(from - lean[Int(from)] * distance * step) % count
                    if part < 0 { part += count }
                    let left = max(1 - distance / reach[part], 0)
                    pixels[index / columns * bytes + index % columns] = UInt8(245 * left)
                }
            }
        }
        Self.blur(result, blur(13))
        Self.blur(result, blur(13))
        // Down to nothing at its end: the last trace of it would still show where the navigation bar begins.
        var light = vImage_Buffer(
            data: pixels, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytes
        )
        _ = vImageTableLookUp_Planar8(&light, &light, Self.ending, vImage_Flags(kvImageNoFlags))
        return result.makeImage()
    }

    /// The size of a blur of so many points.
    private func blur(_ points: CGFloat) -> UInt32 { UInt32((points * shape.scale / shape.grain).rounded()) * 2 + 1 }

    /// The size of a blur in pixels of two points, in as many of the ones there are. It has to be odd.
    private func kernel(_ size: CGFloat) -> UInt32 { UInt32((size / shape.grain).rounded(.down)) * 2 + 1 }

    private static func blur(_ context: CGContext, _ kernel: UInt32) {
        guard let pixels = context.data else { return }
        let rows = vImagePixelCount(context.height), columns = vImagePixelCount(context.width)
        var copy = Data(bytes: pixels, count: context.bytesPerRow * context.height)
        copy.withUnsafeMutableBytes { copy in
            var from = vImage_Buffer(data: copy.baseAddress, height: rows, width: columns, rowBytes: context.bytesPerRow)
            var to = vImage_Buffer(data: pixels, height: rows, width: columns, rowBytes: context.bytesPerRow)
            let flags = vImage_Flags(kvImageEdgeExtend)
            if context.bitsPerPixel == 8 {
                _ = vImageTentConvolve_Planar8(&from, &to, nil, 0, 0, kernel, kernel, 0, flags)
            } else {
                _ = vImageTentConvolve_ARGB8888(&from, &to, nil, 0, 0, kernel, kernel, nil, flags)
            }
        }
    }

    private static func context(_ width: Int, _ height: Int, gray: Bool = false) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: gray ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: (gray ? CGImageAlphaInfo.none : .premultipliedLast).rawValue
        )
    }

    private static func set(_ context: CGContext?, _ column: Int, _ row: Int, _ value: CGFloat) {
        guard let context, let pixels = context.data else { return }
        pixels.storeBytes(of: UInt8(value * 255), toByteOffset: row * context.bytesPerRow + column, as: UInt8.self)
    }

    private static func smooth(_ value: Float) -> Float {
        let x = min(max(value, 0), 1)
        return x * x * (3 - 2 * x)
    }
}
