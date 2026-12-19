import CoreGraphics

/// Where pictures go when several come together: rows of equal height, each picture at its own shape.
enum Mosaic {
    static let gap: CGFloat = 4
    /// One picture on its own.
    static let largest = CGSize(width: 400, height: 320)
    static let width: CGFloat = 480, tallestRow: CGFloat = 220
    /// Beyond this, a picture on its own is cropped, and the whole of it is a click away.
    static let stretch: CGFloat = 3

    static func frames(_ shapes: [CGSize], within width: CGFloat) -> [CGRect] {
        if shapes.count == 1 { return [CGRect(origin: .zero, size: single(shapes[0], within: width))] }
        let width = min(width, Self.width)
        var out: [CGRect] = [], y: CGFloat = 0
        let rows = rows(shapes.count)
        for row in rows {
            let ratios = shapes[row].map { min(max($0.width / max($0.height, 1), 0.6), 2) }, sum = ratios.reduce(0, +)
            let room = width - gap * CGFloat(row.count - 1), height = min(room / sum, tallestRow).rounded(.down)
            // Rows above each other end at the same place. One row is as wide as it needs to be.
            let across = rows.count > 1 ? room : min(height * sum, room).rounded(.down)
            var x: CGFloat = 0, left = across
            for (i, ratio) in ratios.enumerated() {
                let w = i == ratios.count - 1 ? left : (across * ratio / sum).rounded(.down)
                out.append(CGRect(x: x, y: y, width: w, height: height))
                x += w + gap; left -= w
            }
            y += height + gap
        }
        return out
    }

    /// Never larger than the picture itself.
    static func single(_ shape: CGSize, within width: CGFloat) -> CGSize {
        let w = max(shape.width, 1), h = max(shape.height, 1)
        let cropped = CGSize(width: min(w, h * stretch), height: min(h, w * stretch))
        let scale = min(1, min(width, largest.width) / cropped.width, largest.height / cropped.height)
        return CGSize(width: max((cropped.width * scale).rounded(), 1), height: max((cropped.height * scale).rounded(), 1))
    }

    /// Two or three to a row, the larger ones first, and never one left over on its own.
    static func rows(_ count: Int) -> [Range<Int>] {
        guard count > 3 else { return [0..<count] }
        var out: [Range<Int>] = [], at = 0
        while at < count {
            let n = (count - at) % 3 == 0 ? 3 : 2
            out.append(at..<at + n); at += n
        }
        return out
    }
}
