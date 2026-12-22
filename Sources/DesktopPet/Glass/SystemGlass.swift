import AppKit
import SwiftUI

/// The line round the body in each frame of a character's sheet. It is what the body is cut to when
/// the system itself draws it as glass (`SystemGlassView`), so that the glass is in the very shape
/// of the body the scene draws its highlights and its face on.
struct BodyOutlines {
    /// For each frame of the sheet, as many points for each: round the body, starting from the
    /// middle of its underside and going up its left side. In frame units, 0…1 from the frame's
    /// bottom-left corner, y up.
    let frames: [[CGPoint]]

    /// How many points a frame's outline is put into.
    static let points = 48
    /// How wide, in pixels, a frame is looked at in.
    private static let lookWidth = 128

    /// The outlines of all the frames of a sheet.
    init?(drawing image: NSImage, grid: PetGrid) {
        let columns = max(grid.columns, 1), rows = max(grid.rows, 1)
        let cellAspect = (image.size.width / CGFloat(columns)) / (image.size.height / CGFloat(rows))
        let cellWidth = Self.lookWidth
        let cellHeight = max(4, Int((CGFloat(cellWidth) / cellAspect).rounded()))
        let width = columns * cellWidth, height = rows * cellHeight
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bitmapFormat: [], bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap), let data = bitmap.bitmapData else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.draw(
            in: NSRect(x: 0, y: 0, width: width, height: height),
            from: .zero, operation: .copy, fraction: 1, respectFlipped: false,
            hints: [.interpolation: NSImageInterpolation.high.rawValue]
        )
        NSGraphicsContext.restoreGraphicsState()

        var frames: [[CGPoint]] = []
        frames.reserveCapacity(columns * rows)
        for cell in 0..<(columns * rows) {
            frames.append(Self.outline(of: CGRect(x: CGFloat(cell % columns * cellWidth), y: CGFloat(cell / columns * cellHeight),
                                                 width: CGFloat(cellWidth), height: CGFloat(cellHeight)),
                                      in: data, stride: bitmap.bytesPerRow))
        }
        self.frames = frames
    }

    /// The outline drawn in towards the body's middle by `inset`, in frame units of width (x), so
    /// that a glass rim of that width can be left round a middle that is quite clear. A point nearer
    /// the middle than that stays in the middle.
    static func inside(_ outline: [CGPoint], by inset: CGFloat) -> [CGPoint] {
        guard let first = outline.first, outline.count > 2 else { return [] }
        var box = CGRect(origin: first, size: .zero)
        for point in outline.dropFirst() { box = box.union(CGRect(origin: point, size: .zero)) }
        let middle = CGPoint(x: box.midX, y: box.midY)
        return outline.map { point in
            let towards = CGVector(dx: middle.x - point.x, dy: middle.y - point.y)
            let distance = hypot(towards.dx, towards.dy)
            let step = min(inset, distance)
            // No step to make in a point that is not a number's width away: it stays where it is.
            guard distance > 1e-9 else { return middle }
            return CGPoint(x: point.x + towards.dx / distance * step, y: point.y + towards.dy / distance * step)
        }
    }

    /// Where a point of a frame is drawn once the soft body has moved it. `grid` is the body's grid
    /// as `GlassPose` gives it: for each node, where it is drawn and where it rests, a row at a time
    /// from the bottom.
    static func moved(_ point: CGPoint, through grid: [SIMD4<Float>], columns: Int, rows: Int) -> CGPoint {
        let columns = max(columns, 1), rows = max(rows, 1), across = columns + 1
        guard grid.count == across * (rows + 1) else { return point }
        let acrossFrame = min(max(point.x, 0), 1) * CGFloat(columns)
        let upFrame = min(max(point.y, 0), 1) * CGFloat(rows)
        let column = min(Int(acrossFrame), columns - 1), row = min(Int(upFrame), rows - 1)
        let u = acrossFrame - CGFloat(column), v = upFrame - CGFloat(row)
        func drawn(_ column: Int, _ row: Int) -> CGPoint {
            let node = grid[row * across + column]
            return CGPoint(x: CGFloat(node.x), y: CGFloat(node.y))
        }
        let lowerLeft = drawn(column, row), lowerRight = drawn(column + 1, row)
        let upperLeft = drawn(column, row + 1), upperRight = drawn(column + 1, row + 1)
        return CGPoint(
            x: (1 - u) * (1 - v) * lowerLeft.x + u * (1 - v) * lowerRight.x + (1 - u) * v * upperLeft.x + u * v * upperRight.x,
            y: (1 - u) * (1 - v) * lowerLeft.y + u * (1 - v) * lowerRight.y + (1 - u) * v * upperLeft.y + u * v * upperRight.y
        )
    }

    /// The outline of the solid part of `rect` of a bitmap with four bytes to a pixel, seen from above
    /// (its first row is the top one): the left and the right edge of each of its rows, each to
    /// within a part of a pixel, put evenly round the line and starting from the middle of its underside.
    private static func outline(of rect: CGRect, in data: UnsafePointer<UInt8>, stride: Int) -> [CGPoint] {
        let width = Int(rect.width), height = Int(rect.height), left = Int(rect.minX), bottom = Int(rect.minY)
        func alpha(_ x: Int, _ y: Int) -> CGFloat {
            // Past the edge of the cell there is nothing of this frame's body.
            guard x >= 0, x < width else { return 0 }
            return CGFloat(data[(bottom + y) * stride + (left + x) * 4 + 3])
        }
        // How far in from the middle of a pixel the edge is, given the alpha of the pixel outside
        // the body and of the one inside.
        func inset(_ outside: CGFloat, _ inside: CGFloat) -> CGFloat {
            guard inside > outside else { return 0 }
            return 0.5 - (127.5 - outside) / (inside - outside)
        }

        var edges: [(left: CGFloat, right: CGFloat, y: CGFloat, cover: CGFloat)] = []
        for line in 0..<height {
            let y = height - 1 - line
            var first = -1, last = -1
            for x in 0..<width where alpha(x, y) >= 128 {
                if first < 0 { first = x }
                last = x
            }
            guard first >= 0 else { continue }
            let low = alpha(first - 1, y), high = alpha(first, y)
            edges.append((CGFloat(first) - inset(low, high), CGFloat(last + 1) + inset(alpha(last + 1, y), high),
                          CGFloat(line), high / 255))
        }
        guard edges.count >= 2 else { return [] }

        // A row's outline sits in the middle of it, except in the lowest and the highest row, where
        // the body ends somewhere inside the row.
        func point(_ index: Int, left: Bool) -> CGPoint {
            let edge = edges[index]
            let y: CGFloat
            if index == 0 {
                y = edge.y + 1 - edge.cover
            } else if index == edges.count - 1 {
                y = edge.y + edge.cover
            } else {
                y = edge.y + 0.5
            }
            return CGPoint(x: (left ? edge.left : edge.right) / CGFloat(width), y: y / CGFloat(height))
        }

        // Round the body from the middle of its underside, up its left side and back down its right.
        var line: [CGPoint] = [CGPoint(x: (edges[0].left + edges[0].right) / 2 / CGFloat(width), y: point(0, left: true).y)]
        for index in edges.indices { line.append(point(index, left: true)) }
        for index in edges.indices.reversed() { line.append(point(index, left: false)) }
        line.append(line[0])

        var along: [CGFloat] = [0]
        for index in 1..<line.count {
            along.append(along[index - 1] + hypot(line[index].x - line[index - 1].x, line[index].y - line[index - 1].y))
        }
        guard let total = along.last, total > 0 else { return [] }
        var points: [CGPoint] = []
        var segment = 1
        for index in 0..<Self.points {
            let at = total * CGFloat(index) / CGFloat(Self.points)
            while segment < along.count - 1, along[segment] < at { segment += 1 }
            let span = along[segment] - along[segment - 1]
            let share = span > 0 ? (at - along[segment - 1]) / span : 0
            let from = line[segment - 1], to = line[segment]
            points.append(CGPoint(x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share))
        }
        return points
    }
}

/// The body's outline as one closed, smooth curve through its points.
struct Outline: Shape {
    let points: [CGPoint]
    /// The same line drawn smaller inside `points`, when the glass is to be a rim only.
    var inner: [CGPoint] = []

    func path(in rect: CGRect) -> Path {
        var path = Self.curve(points)
        // A hole in the middle, wound the other way round: then the shape is what is left round it.
        if inner.count > 2 { path.addPath(Self.curve(inner.reversed())) }
        return path
    }

    private static func curve(_ points: [CGPoint]) -> Path {
        var path = Path()
        let count = points.count
        guard count > 2 else { return path }
        path.move(to: points[0])
        for index in 0..<count {
            let before = points[(index + count - 1) % count], start = points[index]
            let end = points[(index + 1) % count], after = points[(index + 2) % count]
            path.addCurve(
                to: end,
                control1: CGPoint(x: start.x + (end.x - before.x) / 6, y: start.y + (end.y - before.y) / 6),
                control2: CGPoint(x: end.x - (after.x - start.x) / 6, y: end.y - (after.y - start.y) / 6)
            )
        }
        path.closeSubpath()
        return path
    }
}

/// The pet's body as the system's own Liquid Glass, cut to the body's outline. The system takes in
/// what is behind the window itself and bends it along the rim, so nothing has to be read from the
/// screen and no permission is needed for it.
@available(macOS 26.0, *)
struct SystemGlassBody: View {
    /// Round the body, in the view's coordinates.
    let points: [CGPoint]
    /// The glass's colour: `nil` for none.
    let tint: Color?
    /// `false` for the system's ordinary glass, which is smoked; `true` for its clear glass, which
    /// lets more of what is behind show.
    let clear: Bool
    /// The outline drawn smaller inside the body, when the glass is to be a rim round a middle that
    /// is left quite clear. Empty for glass over the whole body.
    let inner: [CGPoint]
    /// How much of its colour is washed over the body under the glass: 0 none, 1 all of it. A rim
    /// on its own is a shell with nothing in it.
    let wash: Double

    var body: some View {
        ZStack {
            if let tint, wash > 0 { Outline(points: points).fill(tint.opacity(wash)) }
            Rectangle()
                .fill(.clear)
                .glassEffect((clear ? Glass.clear : .regular).tint(tint), in: Outline(points: points, inner: inner))
        }
            .transaction { transaction in
                // The shape is the body's this very frame: nothing is left for the system to animate.
                transaction.animation = nil
            }
    }
}

/// A plain view that counts its points from the top, as the glass's do, so that its layer does the
/// same: a change of place set on the layer then means the same as one set on the points.
final class TopDownView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
}

enum SystemGlass {
    /// Whether this system has Liquid Glass of its own: macOS 26 and later.
    static var isSupported: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }
}
