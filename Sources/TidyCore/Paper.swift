import Foundation
import simd

/// A sheet of paper that can be crumpled. A handful of flat facets joined at creases: the sheet is
/// squeezed inside a shrinking ball and can fold anywhere but hardly stretch, so it buckles the way
/// paper does instead of being scaled down. Worked out once, then any moment can be drawn.
///
/// Lengths are in sheets: the longer side is 1. x goes right, y up, z towards the viewer.
public struct Paper: Sendable {
    /// Where each corner of a facet sits on the flat sheet: (0, 0) is the bottom left, (1, 1) the top right.
    public let uv: [SIMD2<Float>]
    /// The facets, three corners each, counterclockwise on the printed side.
    public let facets: [SIMD3<Int32>]
    /// From flat (the first) to a ball (the last).
    public let stages: [[SIMD3<Float>]]
    /// The sheet's own size, longer side 1.
    public let size: SIMD2<Float>

    /// How big the ball is across. It goes by how much paper there is: a wide photo makes a smaller ball
    /// than a full page, and there is always enough of it to close all the way round.
    public let ball: Float

    /// `aspect`: width over height. The same seed always gives the same crumple.
    public init(aspect: Double, seed: UInt64 = 7, stages count: Int = 30) {
        let a = Float(min(max(aspect, 0.2), 5))
        let size = a >= 1 ? SIMD2<Float>(1, 1 / a) : SIMD2<Float>(a, 1)
        self.size = size
        ball = 2 * (size.x * size.y / 17).squareRoot()
        var rng = Dice(seed)

        // the creases: an uneven grid, so no two facets match
        let cell: Float = 0.082
        let nx = max(3, Int((size.x / cell).rounded())), ny = max(3, Int((size.y / cell).rounded()))
        var uv: [SIMD2<Float>] = []
        for j in 0...ny {
            for i in 0...nx {
                var u = Float(i) / Float(nx), v = Float(j) / Float(ny)
                if i > 0 && i < nx { u += (rng.next() - 0.5) * 0.74 / Float(nx) }
                if j > 0 && j < ny { v += (rng.next() - 0.5) * 0.74 / Float(ny) }
                uv.append(SIMD2(u, v))
            }
        }
        var facets: [SIMD3<Int32>] = []
        for j in 0..<ny {
            for i in 0..<nx {
                let p = Int32(j * (nx + 1) + i), q = p + 1, r = p + Int32(nx + 1), s = r + 1
                if rng.next() < 0.5 { facets.append(SIMD3(p, q, s)); facets.append(SIMD3(p, s, r)) }
                else { facets.append(SIMD3(p, q, r)); facets.append(SIMD3(q, s, r)) }
            }
        }
        self.uv = uv
        self.facets = facets

        // every side of every facet keeps its length; the two facets at a crease resist folding a little
        struct Tie { var a: Int; var b: Int; var rest: Float; var stiff: Float; var bend: Bool }
        let flat = uv.map { SIMD3<Float>(($0.x - 0.5) * size.x, ($0.y - 0.5) * size.y, 0) }
        var ties: [Tie] = []
        var across: [UInt64: Int] = [:]      // side -> the corner facing it
        for f in facets {
            let t = [Int(f.x), Int(f.y), Int(f.z)]
            for k in 0..<3 {
                let a = t[k], b = t[(k + 1) % 3], c = t[(k + 2) % 3]
                let key = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
                if let d = across[key] {
                    ties.append(Tie(a: c, b: d, rest: simd_distance(flat[c], flat[d]), stiff: 0.05, bend: true))
                } else {
                    across[key] = c
                    ties.append(Tie(a: a, b: b, rest: simd_distance(flat[a], flat[b]), stiff: 0.9, bend: false))
                }
            }
        }

        // the middle comes forward a little, so the printed side ends up mostly outside; the rest is
        // uneven, so it crumples instead of wrapping round like a sheet over a bowl
        let reach = simd_length(size) / 2
        let w1 = rng.next() * 6, w2 = rng.next() * 6, w3 = rng.next() * 6
        var p = flat, was = flat
        for i in p.indices {
            let q = flat[i]
            let d = simd_length(q) / reach
            p[i].z = 0.02 * (1 - d * d) + 0.035 * sin(q.x * 13 + q.y * 5 + w1) * cos(q.y * 12 - q.x * 4 + w2) + 0.02 * sin((q.x - q.y) * 17 + w3) + (rng.next() - 0.5) * 0.06
            was[i] = p[i]
        }
        // how far out each corner may sit once it is a ball: uneven, so the ball has dents
        let dent = p.map { _ in 0.75 + 0.25 * rng.next() }
        let r0 = ball / 2
        var out: [[SIMD3<Float>]] = [flat]
        for s in 1...((count - 1) * 4) {
            let u = Float(s) / Float((count - 1) * 4)
            let e = u * u * (3 - 2 * u)
            let hold = reach * 1.04 + (r0 - reach * 1.04) * (1 - pow(1 - e, 1.35))
            let late = max(0, (u - 0.45) / 0.55)
            for i in p.indices {
                let v = (p[i] - was[i]) * 0.86
                was[i] = p[i]
                p[i] += v
                // pushed out against the hand that closes on it, so the ball is never hollow on one side
                let l = simd_length(p[i])
                if l > 1e-4 { p[i] += p[i] / l * (0.004 * late) }
            }
            for _ in 0..<14 {
                for t in ties {
                    let d = p[t.b] - p[t.a]
                    let l = simd_length(d)
                    guard l > 1e-6 else { continue }
                    // a crease folds freely until it is nearly shut
                    let want = t.bend ? max(l, t.rest * 0.34) : t.rest
                    let move = d * ((l - want) / l * 0.5 * (t.bend ? 0.5 : t.stiff))
                    p[t.a] += move; p[t.b] -= move
                }
                for i in p.indices {
                    let cap = hold * (1 - late * (1 - dent[i]))
                    let l = simd_length(p[i])
                    if l > cap { p[i] *= 1 + (cap / l - 1) * 0.9 }
                    // and not much further in than that: folds, not a hole through the middle
                    else if late > 0, l > 1e-4, l < cap * 0.66 { p[i] *= 1 + (cap * 0.66 / l - 1) * 0.14 * late }
                }
            }
            if s % 4 == 0 {
                // the first wrinkles rise out of the flat sheet rather than being there at once
                let k = min(1, Float(s / 4) / 6), w = k * k * (3 - 2 * k)
                out.append(w < 1 ? p.indices.map { flat[$0] + (p[$0] - flat[$0]) * w } : p)
            }
        }
        self.stages = out
    }

    /// The sheet at `t`, 0 flat to 1 a ball.
    public func shape(_ t: Double) -> [SIMD3<Float>] {
        let x = Float(min(max(t, 0), 1)) * Float(stages.count - 1)
        let i = min(stages.count - 2, Int(x)), f = x - Float(i)
        if f < 1e-4 { return stages[i] }
        let a = stages[i], b = stages[i + 1]
        return a.indices.map { a[$0] + (b[$0] - a[$0]) * f }
    }

    /// Small, quick and the same every time for the same seed.
    public struct Dice: Sendable {
        private var s: UInt64
        public init(_ seed: UInt64) { s = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
        /// 0 up to 1.
        public mutating func next() -> Float {
            s ^= s << 13; s ^= s >> 7; s ^= s << 17
            return Float(s >> 40) / Float(1 << 24)
        }
    }
}
