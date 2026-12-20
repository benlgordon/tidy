import AppKit
import simd
import TidyCore

/// Draws a crumpling sheet with a file's own picture printed on it. Plain triangles with a light on
/// them, worked out on the processor, so it looks the same on every Mac and in a picture made off screen.
final class PaperPainter: @unchecked Sendable {
    let paper: Paper
    /// The picture, cropped to what can be seen in it: colour times alpha, then alpha, top row first.
    private let ink: [SIMD4<Float>]
    private let iw: Int, ih: Int
    /// What the sheet is made of where the picture has nothing, and the back of it.
    private let stock: SIMD3<Float>
    /// The fine creases: which way each spot of the sheet leans, over a 256 square.
    private let lean: [SIMD2<Float>]
    /// Where the picture sits in the full icon, 0...1 from the top left: it is drawn back in the same place.
    let crop: CGRect

    /// `image` is drawn at `side` pixels on its longer side.
    init?(image: CGImage, side: Int = 384, seed: UInt64 = 7) {
        // what can be seen of the icon: a page sits inside a square of nothing
        let k = min(1, Double(side) / Double(max(image.width, image.height)))
        let w = max(2, Int(Double(image.width) * k)), h = max(2, Int(Double(image.height) * k))
        guard let px = Self.pixels(of: image, w, h) else { return nil }
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 110 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        guard x1 - x0 > 3, y1 - y0 > 3 else { return nil }
        iw = x1 - x0 + 1; ih = y1 - y0 + 1
        crop = CGRect(x: Double(x0) / Double(w), y: Double(y0) / Double(h), width: Double(iw) / Double(w), height: Double(ih) / Double(h))
        var ink = [SIMD4<Float>](repeating: .zero, count: iw * ih)
        var sum = SIMD3<Float>.zero, n: Float = 0
        for y in 0..<ih {
            for x in 0..<iw {
                let o = ((y + y0) * w + x + x0) * 4
                let c = SIMD4<Float>(Float(px[o]), Float(px[o + 1]), Float(px[o + 2]), Float(px[o + 3])) / 255
                ink[y * iw + x] = c
                if c.w > 0.9 { sum += SIMD3(c.x, c.y, c.z) / c.w; n += 1 }
            }
        }
        self.ink = ink
        // plain paper, with a breath of the picture's own colour
        let mean = n > 0 ? sum / n : SIMD3<Float>(repeating: 1)
        stock = SIMD3<Float>(0.965, 0.96, 0.95) * 0.86 + mean * 0.14
        paper = Paper(aspect: Double(iw) / Double(ih), seed: seed)

        // straight folds across the sheet; each tips what lies past it a little
        var dice = Paper.Dice(seed &+ 91)
        var folds: [(n: SIMD2<Float>, d: Float, k: Float)] = []
        for _ in 0..<64 {
            let a = dice.next() * 2 * .pi
            let n = SIMD2<Float>(cos(a), sin(a)), at = SIMD2<Float>(dice.next(), dice.next())
            folds.append((n, simd_dot(n, at), (dice.next() - 0.5) * 0.30))
        }
        var lean = [SIMD2<Float>](repeating: .zero, count: 256 * 256)
        for y in 0..<256 {
            for x in 0..<256 {
                let p = SIMD2<Float>(Float(x), Float(y)) / 255
                var g = SIMD2<Float>.zero
                for f in folds { g += f.n * (simd_dot(f.n, p) > f.d ? f.k : -f.k) }
                lean[y * 256 + x] = g
            }
        }
        // only the creases themselves: whole sides of the sheet must not tip one way, or the ball would
        // go dark as it turns
        self.lean = Self.sharpened(lean, 256, reach: 22)
    }

    /// What is left of a square field once its own local average is taken away.
    private static func sharpened(_ f: [SIMD2<Float>], _ n: Int, reach: Int) -> [SIMD2<Float>] {
        var sum = [SIMD2<Float>](repeating: .zero, count: (n + 1) * (n + 1))
        for y in 0..<n { for x in 0..<n { sum[(y + 1) * (n + 1) + x + 1] = f[y * n + x] + sum[y * (n + 1) + x + 1] + sum[(y + 1) * (n + 1) + x] - sum[y * (n + 1) + x] } }
        var out = f
        for y in 0..<n {
            let y0 = max(0, y - reach), y1 = min(n, y + reach + 1)
            for x in 0..<n {
                let x0 = max(0, x - reach), x1 = min(n, x + reach + 1)
                let t = sum[y1 * (n + 1) + x1] - sum[y0 * (n + 1) + x1] - sum[y1 * (n + 1) + x0] + sum[y0 * (n + 1) + x0]
                out[y * n + x] -= t / Float((y1 - y0) * (x1 - x0))
            }
        }
        return out
    }

    private static func pixels(of image: CGImage, _ w: Int, _ h: Int) -> [UInt8]? {
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? px : nil
    }

    /// One picture of the sheet. `t`: 0 flat, 1 a ball. `turn`: how it is held. `unit`: pixels in one sheet
    /// (its longer side). The picture is a square `side` pixels across with the sheet's middle in the middle.
    func draw(_ t: Double, turn: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), unit: Double, side: Int, fine: Bool = false) -> CGImage? {
        let ss = fine ? 3 : 2, n = side * ss
        guard n > 0, n <= 6000 else { return nil }
        let shape = paper.shape(t), k = Float(unit) * Float(ss), mid = Float(n) / 2
        let c = Float(min(max(t, 0), 1))
        let wrinkle = min(1, c * 2.2)                 // the fine creases come with the first squeeze
        let solid = min(1, max(0, (c - 0.06) / 0.3))   // what was see-through in the icon becomes paper
        let deep = min(1, max(0, (c - 0.35) / 0.65))   // the folds of the ball are darker than its face
        let r = paper.ball / 2, fold = 1.1 + 0.9 * deep

        let at = shape.map { turn.act($0) }
        var depth = [Float](repeating: -.greatestFiniteMagnitude, count: n * n)
        var color = [SIMD4<Float>](repeating: .zero, count: n * n)
        let light = simd_normalize(SIMD3<Float>(-0.46, 0.66, 0.60)), flat: Float = light.z
        let uv = paper.uv

        depth.withUnsafeMutableBufferPointer { depth in
        color.withUnsafeMutableBufferPointer { color in
        ink.withUnsafeBufferPointer { ink in
        lean.withUnsafeBufferPointer { lean in
            for f in paper.facets {
                let ia = Int(f.x), ib = Int(f.y), ic = Int(f.z)
                let a = at[ia], b = at[ib], d = at[ic]
                let e1 = b - a, e2 = d - a
                var nn = simd_cross(e1, e2)
                let area = simd_length(nn)
                guard area > 1e-9 else { continue }
                nn /= area
                let front = nn.z >= 0
                // the facet's own axes along the sheet, to lean the light by the fine creases
                let du = uv[ib] - uv[ia], dv = uv[ic] - uv[ia]
                let det = du.x * dv.y - du.y * dv.x
                var tx = SIMD3<Float>(1, 0, 0), ty = SIMD3<Float>(0, 1, 0)
                if abs(det) > 1e-9 {
                    tx = simd_normalize((e1 * dv.y - e2 * du.y) / det); ty = simd_normalize((e2 * du.x - e1 * dv.x) / det)
                }
                let face = front ? nn : -nn
                let pa = SIMD2<Float>(mid + a.x * k, mid - a.y * k), pb = SIMD2<Float>(mid + b.x * k, mid - b.y * k), pd = SIMD2<Float>(mid + d.x * k, mid - d.y * k)
                let w = (pb.x - pa.x) * (pd.y - pa.y) - (pb.y - pa.y) * (pd.x - pa.x)
                guard abs(w) > 1e-6 else { continue }
                let x0 = max(0, Int(min(pa.x, pb.x, pd.x).rounded(.down))), x1 = min(n - 1, Int(max(pa.x, pb.x, pd.x).rounded(.up)))
                let y0 = max(0, Int(min(pa.y, pb.y, pd.y).rounded(.down))), y1 = min(n - 1, Int(max(pa.y, pb.y, pd.y).rounded(.up)))
                guard x0 <= x1, y0 <= y1 else { continue }
                for y in y0...y1 {
                    for x in x0...x1 {
                        let q = SIMD2<Float>(Float(x) + 0.5, Float(y) + 0.5)
                        let wb = ((q.x - pa.x) * (pd.y - pa.y) - (q.y - pa.y) * (pd.x - pa.x)) / w
                        let wd = ((pb.x - pa.x) * (q.y - pa.y) - (pb.y - pa.y) * (q.x - pa.x)) / w
                        let wa = 1 - wb - wd
                        guard wa >= -1e-4, wb >= -1e-4, wd >= -1e-4 else { continue }
                        let z = a.z * wa + b.z * wb + d.z * wd
                        let o = y * n + x
                        guard z > depth[o] else { continue }
                        let s = uv[ia] * wa + uv[ib] * wb + uv[ic] * wd
                        // the print
                        let fx = min(max(s.x, 0), 1) * Float(iw) - 0.5, fy = (1 - min(max(s.y, 0), 1)) * Float(ih) - 0.5
                        let ix = Int(fx.rounded(.down)), iy = Int(fy.rounded(.down))
                        let gx = fx - Float(ix), gy = fy - Float(iy)
                        let xa = min(max(ix, 0), iw - 1), xb = min(max(ix + 1, 0), iw - 1), ya = min(max(iy, 0), ih - 1), yb = min(max(iy + 1, 0), ih - 1)
                        let top = ink[ya * iw + xa] * (1 - gx) + ink[ya * iw + xb] * gx
                        let low = ink[yb * iw + xa] * (1 - gx) + ink[yb * iw + xb] * gx
                        var tex = top * (1 - gy) + low * gy
                        let fill = (1 - tex.w) * solid
                        tex += SIMD4(stock * fill, fill)
                        guard tex.w > 0.02 else { continue }
                        if !front {
                            // the back: bare paper, the print only just coming through
                            let through = SIMD3(tex.x, tex.y, tex.z) / tex.w
                            tex = SIMD4((stock * 0.95 + through * 0.05) * tex.w, tex.w)
                        }
                        let g = lean[Int(min(max(s.y, 0), 1) * 255) * 256 + Int(min(max(s.x, 0), 1) * 255)] * wrinkle
                        let nrm = simd_normalize(face - tx * g.x * fold - ty * g.y * fold)
                        let lit = max(0, simd_dot(nrm, light)) / flat
                        // flat on the desktop it is lit exactly as Finder shows it; paper lets light through,
                        // so even a fold facing away stays bright
                        var shade = (0.69 + 0.31 * lit) * (1 - 0.01 * wrinkle)
                        if deep > 0 {
                            let p = a * wa + b * wb + d * wd
                            let out = min(1, simd_length(p) / r)
                            shade *= 1 - deep * 0.34 * (1 - out * out) - deep * 0.10 * max(0, -p.y / r)
                        }
                        depth[o] = z
                        // shadows on paper go a little blue
                        let dim = max(0, 1 - shade)
                        let rgb = SIMD3(tex.x, tex.y, tex.z) * min(shade, 1.16) * SIMD3(1 - 0.06 * dim, 1 - 0.02 * dim, 1 + 0.06 * dim)
                        color[o] = SIMD4(simd_min(rgb, SIMD3(repeating: tex.w)), tex.w)
                    }
                }
            }
        }}}}

        // several spots to a pixel: no jagged edge anywhere
        var px = [UInt8](repeating: 0, count: side * side * 4)
        let div = 255 / Float(ss * ss)
        for y in 0..<side {
            for x in 0..<side {
                var s = SIMD4<Float>.zero
                for j in 0..<ss { for i in 0..<ss { s += color[(y * ss + j) * n + x * ss + i] } }
                guard s.w > 0 else { continue }
                s *= div
                let o = (y * side + x) * 4
                px[o] = UInt8(min(255, s.x + 0.5)); px[o + 1] = UInt8(min(255, s.y + 0.5)); px[o + 2] = UInt8(min(255, s.z + 0.5)); px[o + 3] = UInt8(min(255, s.w + 0.5))
            }
        }
        guard let data = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
