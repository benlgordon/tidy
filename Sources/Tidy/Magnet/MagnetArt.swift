import AppKit
import UniformTypeIdentifiers

/// The magnet charm: a small pearl horseshoe with one blue stone in its crown and a ring to hang
/// by. Drawn in code so it stays sharp at every size, from the notch to the pointer.
enum MagnetArt {
    /// The charm's box is this wide for a height of 1.
    static let aspect: CGFloat = 0.72
    /// Where the ring's hole is, from the bottom left of a box of height 1: it hangs from here.
    static let hook = CGPoint(x: aspect / 2, y: 0.885)
    /// The middle of the gap between the two poles, where it touches things.
    static let mouth = CGPoint(x: aspect / 2, y: 0.20)

    static let stone = NSColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 1)

    private static var cache: [String: CGImage] = [:]

    /// The charm `height` points tall, at `scale` pixels a point. `lit`: the stone alight.
    static func image(height: CGFloat, scale: CGFloat = 2, lit: Bool = false) -> CGImage? {
        let key = "\(Int(height * 10))-\(Int(scale * 10))-\(lit)"
        if let c = cache[key] { return c }
        // room around it for the stone's light
        let pad = MagnetArt.pad(height: height)
        let w = Int(((height * aspect + 2 * pad) * scale).rounded(.up)), h = Int(((height + 2 * pad) * scale).rounded(.up))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: pad, y: pad)
        draw(in: ctx, height: height, lit: lit)
        let img = ctx.makeImage()
        cache[key] = img
        return img
    }

    /// How far `image` reaches past the charm's own box on each side, in points.
    static func pad(height: CGFloat) -> CGFloat { (height * 0.2).rounded(.up) }

    /// Draws it with its box's bottom left at the origin.
    static func draw(in ctx: CGContext, height s: CGFloat, lit: Bool) {
        let u = s / 100
        let cx = aspect * s / 2
        let thick = 23 * u, reach = 21.5 * u       // the bar's width; the arch's radius along its middle
        let foot = 3.5 * u, yc = 47 * u            // where the poles end; the arch's centre
        let round = 3.2 * u

        // the horseshoe: a U along its middle, given its width, then its corners softened
        let mid = CGMutablePath()
        mid.move(to: CGPoint(x: cx - reach, y: foot + round))
        mid.addLine(to: CGPoint(x: cx - reach, y: yc))
        mid.addArc(center: CGPoint(x: cx, y: yc), radius: reach, startAngle: .pi, endAngle: 0, clockwise: true)
        mid.addLine(to: CGPoint(x: cx + reach, y: foot + round))
        let core = mid.copy(strokingWithWidth: thick - 2 * round, lineCap: .butt, lineJoin: .round, miterLimit: 10)
        let shoe = core.union(core.copy(strokingWithWidth: 2 * round, lineCap: .round, lineJoin: .round, miterLimit: 10))

        // the ring it hangs by, set into the top of the arch
        let ringC = CGPoint(x: cx, y: hook.y * s), ringR = 6.3 * u, ringW = 4.6 * u
        let ringMid = CGPath(ellipseIn: CGRect(x: ringC.x - ringR, y: ringC.y - ringR, width: 2 * ringR, height: 2 * ringR), transform: nil)
        let ring = ringMid.copy(strokingWithWidth: ringW, lineCap: .round, lineJoin: .round, miterLimit: 10)

        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        func gradient(_ stops: [(CGFloat, NSColor)]) -> CGGradient {
            CGGradient(colorsSpace: space, colors: stops.map { $0.1.cgColor } as CFArray, locations: stops.map { $0.0 })!
        }

        /// Pearl: a soft white body that turns cool toward the lower right, a breath of pink and
        /// blue in it, light caught along the upper left edge and shade along the lower right.
        func pearl(_ shape: CGPath, box: CGRect, depth: CGFloat) {
            ctx.saveGState()
            ctx.addPath(shape); ctx.clip()
            ctx.drawLinearGradient(gradient([(0, NSColor(red: 1, green: 1, blue: 1, alpha: 1)),
                                             (0.45, NSColor(red: 0.955, green: 0.955, blue: 0.972, alpha: 1)),
                                             (1, NSColor(red: 0.80, green: 0.82, blue: 0.90, alpha: 1))]),
                                   start: CGPoint(x: box.minX, y: box.maxY), end: CGPoint(x: box.maxX, y: box.minY), options: [])
            // mother of pearl: faint colour that shifts across it
            ctx.drawRadialGradient(gradient([(0, NSColor(red: 1, green: 0.80, blue: 0.90, alpha: 0.42)), (1, NSColor(red: 1, green: 0.80, blue: 0.90, alpha: 0))]),
                                   startCenter: CGPoint(x: box.minX + box.width * 0.22, y: box.minY + box.height * 0.30), startRadius: 0,
                                   endCenter: CGPoint(x: box.minX + box.width * 0.22, y: box.minY + box.height * 0.30), endRadius: box.width * 0.55, options: [])
            ctx.drawRadialGradient(gradient([(0, NSColor(red: 0.70, green: 0.86, blue: 1, alpha: 0.50)), (1, NSColor(red: 0.70, green: 0.86, blue: 1, alpha: 0))]),
                                   startCenter: CGPoint(x: box.minX + box.width * 0.80, y: box.minY + box.height * 0.62), startRadius: 0,
                                   endCenter: CGPoint(x: box.minX + box.width * 0.80, y: box.minY + box.height * 0.62), endRadius: box.width * 0.6, options: [])
            // the roundness: shade inside the lower right edge, light inside the upper left
            let hole = CGMutablePath()
            hole.addRect(box.insetBy(dx: -40 * u, dy: -40 * u))
            hole.addPath(shape)
            ctx.setShadow(offset: CGSize(width: -depth * 0.55, height: depth * 0.7), blur: depth * 1.5, color: NSColor(red: 0.26, green: 0.30, blue: 0.50, alpha: 0.55).cgColor)
            ctx.addPath(hole); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath(using: .evenOdd)
            ctx.setShadow(offset: CGSize(width: depth * 0.5, height: -depth * 0.6), blur: depth * 1.1, color: NSColor(white: 1, alpha: 0.95).cgColor)
            ctx.addPath(hole); ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()
        }

        let shoeBox = shoe.boundingBoxOfPath

        // the ring first: the arch sits over its lower edge
        pearl(ring, box: ring.boundingBoxOfPath, depth: 1.5 * u)
        ctx.saveGState()
        ctx.addPath(ring); ctx.setStrokeColor(NSColor(red: 0.42, green: 0.46, blue: 0.62, alpha: 0.38).cgColor); ctx.setLineWidth(max(0.5, 0.45 * u)); ctx.strokePath()
        ctx.restoreGState()

        pearl(shoe, box: shoeBox, depth: 4.2 * u)

        // light caught along the outside of the arch and down the left pole, soft like a glaze
        ctx.saveGState()
        ctx.addPath(shoe); ctx.clip()
        ctx.setShadow(offset: .zero, blur: 2.2 * u, color: NSColor(white: 1, alpha: 0.9).cgColor)
        ctx.setStrokeColor(NSColor(white: 1, alpha: 0.92).cgColor)
        ctx.setLineCap(.round)
        ctx.setLineWidth(3.0 * u)
        let glint = CGMutablePath()
        glint.addArc(center: CGPoint(x: cx, y: yc), radius: reach + thick * 0.24, startAngle: .pi * 0.93, endAngle: .pi * 0.60, clockwise: true)
        ctx.addPath(glint); ctx.strokePath()
        ctx.setLineWidth(2.2 * u)
        ctx.move(to: CGPoint(x: cx - reach - thick * 0.24, y: yc - 6 * u))
        ctx.addLine(to: CGPoint(x: cx - reach - thick * 0.24, y: foot + 16 * u))
        ctx.strokePath()
        ctx.setLineWidth(1.6 * u)
        let glint2 = CGMutablePath()
        glint2.addArc(center: CGPoint(x: cx, y: yc), radius: reach + thick * 0.26, startAngle: .pi * 0.36, endAngle: .pi * 0.26, clockwise: true)
        ctx.addPath(glint2); ctx.strokePath()
        ctx.restoreGState()

        // the poles: a fine groove a little above each end, the way a magnet's tips are set apart
        for side in [-1.0, 1.0] as [CGFloat] {
            let x = cx + side * reach, y = foot + 12.5 * u
            ctx.saveGState()
            ctx.addPath(shoe); ctx.clip()
            ctx.setLineWidth(max(0.6, 0.9 * u))
            ctx.setStrokeColor(NSColor(red: 0.36, green: 0.40, blue: 0.58, alpha: 0.42).cgColor)
            ctx.move(to: CGPoint(x: x - thick / 2, y: y)); ctx.addLine(to: CGPoint(x: x + thick / 2, y: y)); ctx.strokePath()
            ctx.setStrokeColor(NSColor(white: 1, alpha: 0.85).cgColor)
            ctx.move(to: CGPoint(x: x - thick / 2, y: y - 1.0 * u)); ctx.addLine(to: CGPoint(x: x + thick / 2, y: y - 1.0 * u)); ctx.strokePath()
            ctx.restoreGState()
        }

        // a hairline all round, so it holds its edge on white as well as on black
        ctx.saveGState()
        ctx.addPath(shoe); ctx.setStrokeColor(NSColor(red: 0.42, green: 0.46, blue: 0.62, alpha: 0.38).cgColor); ctx.setLineWidth(max(0.5, 0.45 * u)); ctx.strokePath()
        ctx.restoreGState()

        // the stone in the crown of the arch
        let g = CGPoint(x: cx, y: yc + reach), gr = 7.4 * u
        if lit {
            ctx.saveGState()
            ctx.drawRadialGradient(gradient([(0, stone.withAlphaComponent(0.75)), (0.45, stone.withAlphaComponent(0.28)), (1, stone.withAlphaComponent(0))]),
                                   startCenter: g, startRadius: 0, endCenter: g, endRadius: gr * 3.1, options: [])
            ctx.restoreGState()
        }
        // its setting: a sunk ring of pearl
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: g.x - gr - 1.6 * u, y: g.y - gr - 1.6 * u, width: 2 * (gr + 1.6 * u), height: 2 * (gr + 1.6 * u)))
        ctx.clip()
        ctx.drawLinearGradient(gradient([(0, NSColor(red: 0.70, green: 0.73, blue: 0.84, alpha: 1)), (1, NSColor(white: 1, alpha: 1))]),
                               start: CGPoint(x: g.x - gr, y: g.y + gr), end: CGPoint(x: g.x + gr, y: g.y - gr), options: [])
        ctx.restoreGState()
        // cut like a brilliant: eight facets round a table, each its own shade of blue
        let deep = NSColor(red: 0.0, green: 0.30, blue: 0.86, alpha: 1), bright = NSColor(red: 0.40, green: 0.76, blue: 1, alpha: 1)
        func mix(_ k: CGFloat) -> NSColor { deep.blended(withFraction: k, of: bright) ?? stone }
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: g.x - gr, y: g.y - gr, width: 2 * gr, height: 2 * gr)); ctx.clip()
        ctx.setFillColor(stone.cgColor); ctx.fill(CGRect(x: g.x - gr, y: g.y - gr, width: 2 * gr, height: 2 * gr))
        let facets = 8, table = gr * 0.52
        for i in 0..<facets {
            let a0 = CGFloat(i) / CGFloat(facets) * 2 * .pi + .pi / 8, a1 = a0 + 2 * .pi / CGFloat(facets)
            let am = (a0 + a1) / 2
            // lit from the upper left
            let k = (cos(am - .pi * 0.75) + 1) / 2
            ctx.setFillColor(mix(lit ? min(1, 0.35 + k * 0.8) : 0.08 + k * 0.84).cgColor)
            ctx.move(to: CGPoint(x: g.x + cos(a0) * table, y: g.y + sin(a0) * table))
            ctx.addLine(to: CGPoint(x: g.x + cos(a0) * gr * 1.1, y: g.y + sin(a0) * gr * 1.1))
            ctx.addLine(to: CGPoint(x: g.x + cos(a1) * gr * 1.1, y: g.y + sin(a1) * gr * 1.1))
            ctx.addLine(to: CGPoint(x: g.x + cos(a1) * table, y: g.y + sin(a1) * table))
            ctx.closePath(); ctx.fillPath()
        }
        // the table
        let top = CGMutablePath()
        for i in 0..<facets {
            let a = CGFloat(i) / CGFloat(facets) * 2 * .pi + .pi / 8
            let p = CGPoint(x: g.x + cos(a) * table, y: g.y + sin(a) * table)
            if i == 0 { top.move(to: p) } else { top.addLine(to: p) }
        }
        top.closeSubpath()
        ctx.addPath(top); ctx.clip()
        ctx.drawLinearGradient(gradient([(0, mix(lit ? 1 : 0.92)), (1, mix(lit ? 0.6 : 0.30))]),
                               start: CGPoint(x: g.x - table, y: g.y + table), end: CGPoint(x: g.x + table, y: g.y - table), options: [])
        ctx.restoreGState()
        // a spark on it
        ctx.saveGState()
        ctx.setFillColor(NSColor(white: 1, alpha: 0.95).cgColor)
        ctx.fillEllipse(in: CGRect(x: g.x - gr * 0.50, y: g.y + gr * 0.16, width: gr * 0.42, height: gr * 0.30))
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: g.x - gr, y: g.y - gr, width: 2 * gr, height: 2 * gr))
        ctx.setStrokeColor(NSColor(red: 0.0, green: 0.18, blue: 0.55, alpha: 0.55).cgColor); ctx.setLineWidth(max(0.5, 0.5 * u)); ctx.strokePath()
        ctx.restoreGState()
    }

    #if TIDY_DEV
    /// --preview-magnet <folder>: the charm large and at the sizes it is used, on dark and on light.
    @MainActor static func preview(to out: URL) {
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let size = CGSize(width: 900, height: 520)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
        ctx.scaleBy(x: 2, y: 2)
        ctx.setFillColor(NSColor(white: 0.07, alpha: 1).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 450, height: 520))
        ctx.setFillColor(NSColor(white: 0.96, alpha: 1).cgColor); ctx.fill(CGRect(x: 450, y: 0, width: 450, height: 520))
        for (k, x0) in [CGFloat(0), 450].enumerated() {
            for (i, h) in [CGFloat(300), 300, 64, 44, 30].enumerated() {
                let lit = i == 1
                guard let img = image(height: h, scale: 2, lit: lit) else { continue }
                let p = pad(height: h)
                let w = h * aspect + 2 * p, hh = h + 2 * p
                let x: CGFloat, y: CGFloat
                switch i {
                case 0: x = x0 + 10; y = 190
                case 1: x = x0 + 225; y = 190
                case 2: x = x0 + 40; y = 60
                case 3: x = x0 + 140; y = 70
                default: x = x0 + 220; y = 78
                }
                _ = k
                ctx.draw(img, in: CGRect(x: x, y: y, width: w, height: hh))
            }
        }
        try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("magnet.png"))
        print("saved \(out.path)/magnet.png")
        // the charm alone, for films and the site
        func save(_ cg: CGImage?, _ name: String) {
            guard let cg else { return }
            try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name))
        }
        save(image(height: 300, scale: 2, lit: false), "charm.png")
        save(image(height: 300, scale: 2, lit: true), "charm-lit.png")
        for k in 0..<6 { save(Dust.film(side: 72, seed: UInt64(k) &* 7919 &+ 13), "dust-\(k).png") }
        var r = CGRect(x: 0, y: 0, width: 256, height: 256)
        save(NSWorkspace.shared.icon(for: .zip).cgImage(forProposedRect: &r, context: nil, hints: nil), "zip.png")
        // the sealed bag of the pictures named in TIDY_BAG_IMAGES (comma separated), as Vacuum Seal draws it
        if let list = ProcessInfo.processInfo.environment["TIDY_BAG_IMAGES"] {
            let imgs = list.split(separator: ",").compactMap { NSImage(contentsOfFile: String($0)) }
            let bag = SealStage.bagIcon(images: imgs, cols: imgs.count)
            var br = CGRect(x: 0, y: 0, width: 512, height: 512)
            save(bag.cgImage(forProposedRect: &br, context: nil, hints: nil), "bag.png")
        }
        if ProcessInfo.processInfo.environment["TIDY_ART_ONLY"] != nil { exit(0) }
        MagnetScene.preview(to: out)
        exit(0)
    }
    #endif
}
