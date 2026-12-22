import SwiftUI

/// Places an accessory on a pet: hats lean with the head, glasses sit on the eyes, scarves go round the neck.
struct PetOutfit: View {
    let accessory: PetAccessory
    let art: PetArt
    let size: CGFloat

    /// Extra room around the pet's square, so a tall hat isn't cut off.
    static let margin: CGFloat = 0.3

    private var tilt: Angle { .degrees(art.tilt) }

    var body: some View {
        ZStack {
            switch accessory {
            case .none: EmptyView()
            case .halo: head(width: 1.2, ratio: 0.3, sink: -0.13)
            case .sparkle:
                object(width: 0.2, ratio: 1).position(point(0.93, 0.17))
                object(width: 0.11, ratio: 1).position(point(0.84, 0.03))
                object(width: 0.13, ratio: 1).position(point(0.05, 0.3))
            case .bow:
                // Pinned to one side of the head.
                object(width: art.headWidth * 0.78, ratio: 0.68).rotationEffect(tilt + .degrees(16))
                    .position(along(art.headTop, right: art.headWidth * 0.34, up: 0.0))
            case .sprout: head(width: 0.72, ratio: 0.85, sink: 0.04)
            case .beanie: head(width: 1.16, ratio: 0.72, sink: 0.10)
            case .flower: head(width: 1.18, ratio: 0.36, sink: 0.065)
            case .crown: head(width: 0.88, ratio: 0.72, sink: 0.045)
            case .party: head(width: 0.72, ratio: 1.3, sink: 0.05)
            case .wizard: head(width: 1.34, ratio: 0.95, sink: 0.085)
            case .glasses, .shades:
                object(width: art.eyeGap * 2.05, ratio: 0.42).rotationEffect(tilt)
                    .position(x: art.face.x * size, y: art.face.y * size)
            case .scarf:
                object(width: art.neckWidth * 1.12, ratio: 0.72).rotationEffect(tilt * 0.3)
                    .position(x: art.neck.x * size, y: (art.neck.y + 0.045) * size)
            case .bowtie:
                object(width: art.neckWidth * 0.62, ratio: 0.55).rotationEffect(tilt * 0.3)
                    .position(x: art.neck.x * size, y: art.neck.y * size)
            case .medal:
                // Hangs inside the body, also on pets whose neck is near the ground.
                object(width: 0.17, ratio: 1.25).rotationEffect(tilt * 0.3)
                    .position(x: art.neck.x * size, y: min(art.neck.y + 0.06, 0.8) * size)
            }
        }
        .frame(width: size, height: size)
    }

    private func object(width: CGFloat, ratio: CGFloat) -> some View {
        PetObject(accessory: accessory).frame(width: width * size, height: width * ratio * size)
    }

    /// On top of the head. `width` is relative to the head; `sink` is how far it's pulled down over it.
    private func head(width: CGFloat, ratio: CGFloat, sink: CGFloat) -> some View {
        let w = art.headWidth * width
        return object(width: w, ratio: ratio).rotationEffect(tilt).position(along(art.headTop, right: 0, up: w * ratio / 2 - sink))
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * size, y: y * size) }

    /// Moves from a point in the head's own directions.
    private func along(_ start: CGPoint, right: CGFloat, up: CGFloat) -> CGPoint {
        let a = tilt.radians
        return CGPoint(x: (start.x + right * cos(a) + up * sin(a)) * size, y: (start.y + right * sin(a) - up * cos(a)) * size)
    }

    // MARK: As a picture

    private struct Key: Hashable { var accessory: PetAccessory, pet: String, size: CGFloat, scale: CGFloat }
    @MainActor private static var cache: [Key: CGImage] = [:]

    /// The outfit as one picture with `margin` around it, for the animated pets.
    @MainActor static func image(_ accessory: PetAccessory, on pet: String, size: CGFloat, scale: CGFloat) -> CGImage? {
        guard accessory != .none else { return nil }
        let key = Key(accessory: accessory, pet: pet, size: size, scale: scale)
        if let image = cache[key] { return image }
        let renderer = ImageRenderer(content: PetOutfit(accessory: accessory, art: .of(pet), size: size).padding(size * margin))
        renderer.scale = scale
        if cache.count > 80 { cache.removeAll() }
        cache[key] = renderer.cgImage
        return cache[key]
    }
}

/// One wardrobe object, drawn to fill its frame. The same drawing is used on the shelf and on the pet.
struct PetObject: View {
    let accessory: PetAccessory

    /// Width to height, for the shelf.
    var aspect: CGFloat {
        switch accessory {
        case .halo: return 3
        case .bow: return 1.45
        case .beanie, .crown, .scarf: return 1.39
        case .flower: return 2.7
        case .party: return 0.77
        case .wizard: return 1.05
        case .glasses, .shades: return 2.38
        case .bowtie: return 1.8
        case .medal: return 0.8
        case .sprout: return 1.18
        case .none, .sparkle: return 1
        }
    }

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * h) }
            func box(_ x: CGFloat, _ y: CGFloat, _ bw: CGFloat, _ bh: CGFloat) -> CGRect { CGRect(x: x * w, y: y * h, width: bw * w, height: bh * h) }
            func shade(_ light: Color, _ dark: Color, from: CGFloat = 0, to: CGFloat = 1) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors: [light, dark]), startPoint: p(0.3, from), endPoint: p(0.7, to))
            }
            let line = max(0.6, w * 0.02)

            switch accessory {
            case .none:
                var cross = Path()
                cross.addEllipse(in: box(0.12, 0.12, 0.76, 0.76))
                cross.move(to: p(0.23, 0.77)); cross.addLine(to: p(0.77, 0.23))
                context.stroke(cross, with: .color(.gray.opacity(0.55)), lineWidth: w * 0.07)

            case .sparkle:
                var star = Path()
                star.move(to: p(0.5, 0))
                star.addQuadCurve(to: p(1, 0.5), control: p(0.58, 0.42))
                star.addQuadCurve(to: p(0.5, 1), control: p(0.58, 0.58))
                star.addQuadCurve(to: p(0, 0.5), control: p(0.42, 0.58))
                star.addQuadCurve(to: p(0.5, 0), control: p(0.42, 0.42))
                context.fill(star, with: shade(Color(red: 1, green: 0.88, blue: 0.4), Color(red: 0.98, green: 0.68, blue: 0.12)))

            case .bow, .bowtie:
                let pink = accessory == .bow
                let light = pink ? Color(red: 1, green: 0.56, blue: 0.72) : Color(red: 0.93, green: 0.30, blue: 0.33)
                let dark = pink ? Color(red: 0.89, green: 0.28, blue: 0.50) : Color(red: 0.66, green: 0.12, blue: 0.20)
                if pink {
                    for side in [-1.0, 1.0] {
                        var tail = Path()
                        tail.move(to: p(0.5, 0.45))
                        tail.addLine(to: p(0.5 + side * 0.30, 0.98))
                        tail.addLine(to: p(0.5 + side * 0.19, 0.88))
                        tail.addLine(to: p(0.5 + side * 0.08, 1))
                        tail.closeSubpath()
                        context.fill(tail, with: .color(dark))
                    }
                }
                let bottom = pink ? 0.8 : 1.0
                for side in [-1.0, 1.0] {
                    var wing = Path()
                    wing.move(to: p(0.5, bottom * 0.5))
                    wing.addCurve(to: p(0.5 + side * 0.48, bottom * 0.12), control1: p(0.5 + side * 0.16, bottom * 0.1), control2: p(0.5 + side * 0.36, -0.03))
                    wing.addQuadCurve(to: p(0.5 + side * 0.48, bottom * 0.88), control: p(0.5 + side * 0.54, bottom * 0.5))
                    wing.addCurve(to: p(0.5, bottom * 0.5), control1: p(0.5 + side * 0.36, bottom * 1.03), control2: p(0.5 + side * 0.16, bottom * 0.9))
                    context.fill(wing, with: shade(light, dark, to: bottom))
                    var fold = Path()
                    fold.move(to: p(0.5 + side * 0.1, bottom * 0.46))
                    fold.addLine(to: p(0.5 + side * 0.3, bottom * 0.32))
                    context.stroke(fold, with: .color(dark.opacity(0.65)), style: StrokeStyle(lineWidth: line * 1.3, lineCap: .round))
                }
                context.fill(Path(roundedRect: box(0.41, bottom * 0.3, 0.18, bottom * 0.4), cornerRadius: w * 0.05), with: shade(light, dark, to: bottom))

            case .sprout:
                var stem = Path()
                stem.move(to: p(0.5, 1))
                stem.addQuadCurve(to: p(0.5, 0.42), control: p(0.44, 0.7))
                context.stroke(stem, with: .color(Color(red: 0.36, green: 0.62, blue: 0.25)), style: StrokeStyle(lineWidth: w * 0.08, lineCap: .round))
                for side in [-1.0, 1.0] {
                    var leaf = Path()
                    leaf.move(to: p(0.5, 0.48))
                    leaf.addCurve(to: p(0.5 + side * 0.5, 0.12), control1: p(0.5 + side * 0.08, 0.05), control2: p(0.5 + side * 0.34, -0.06))
                    leaf.addCurve(to: p(0.5, 0.48), control1: p(0.5 + side * 0.46, 0.44), control2: p(0.5 + side * 0.22, 0.58))
                    context.fill(leaf, with: shade(Color(red: 0.58, green: 0.84, blue: 0.36), Color(red: 0.32, green: 0.64, blue: 0.24), to: 0.6))
                    var vein = Path()
                    vein.move(to: p(0.5 + side * 0.06, 0.42)); vein.addLine(to: p(0.5 + side * 0.36, 0.18))
                    context.stroke(vein, with: .color(.white.opacity(0.45)), lineWidth: line)
                }

            case .glasses, .shades:
                let dark = accessory == .shades
                let frame = dark ? Color(red: 0.12, green: 0.11, blue: 0.17) : Color(red: 0.36, green: 0.22, blue: 0.62)
                for x in [0.04, 0.55] {
                    let lens = dark ? Path(roundedRect: box(x, 0.12, 0.41, 0.8), cornerRadii: RectangleCornerRadii(topLeading: h * 0.12, bottomLeading: h * 0.42, bottomTrailing: h * 0.42, topTrailing: h * 0.12))
                        : Path(ellipseIn: box(x, 0.05, 0.41, 0.92))
                    context.fill(lens, with: dark ? shade(Color(red: 0.32, green: 0.28, blue: 0.5), Color(red: 0.07, green: 0.06, blue: 0.12)) : .color(.white.opacity(0.22)))
                    context.stroke(lens, with: .color(frame), lineWidth: w * 0.035)
                    var shine = Path()
                    shine.move(to: p(x + 0.1, 0.52)); shine.addLine(to: p(x + 0.2, 0.26))
                    context.stroke(shine, with: .color(.white.opacity(dark ? 0.55 : 0.8)), style: StrokeStyle(lineWidth: w * 0.022, lineCap: .round))
                }
                var bridge = Path()
                bridge.move(to: p(0.44, 0.4)); bridge.addQuadCurve(to: p(0.56, 0.4), control: p(0.5, 0.18))
                context.stroke(bridge, with: .color(frame), style: StrokeStyle(lineWidth: w * 0.035, lineCap: .round))

            case .beanie:
                let light = Color(red: 0.40, green: 0.56, blue: 0.95), dark = Color(red: 0.24, green: 0.34, blue: 0.76)
                var cap = Path()
                cap.move(to: p(0.08, 0.76))
                cap.addCurve(to: p(0.92, 0.76), control1: p(0.08, 0.02), control2: p(0.92, 0.02))
                cap.closeSubpath()
                context.fill(cap, with: shade(light, dark))
                for x in [0.28, 0.42, 0.58, 0.72] {
                    var rib = Path()
                    rib.move(to: p(x, 0.74)); rib.addQuadCurve(to: p(0.5 + (x - 0.5) * 0.35, 0.24), control: p(x + (x - 0.5) * 0.08, 0.45))
                    context.stroke(rib, with: .color(dark.opacity(0.5)), lineWidth: line)
                }
                context.fill(Path(roundedRect: box(0.02, 0.68, 0.96, 0.30), cornerRadius: h * 0.13), with: shade(Color(red: 0.97, green: 0.96, blue: 1), Color(red: 0.82, green: 0.82, blue: 0.95), from: 0.66))
                for i in 1..<11 {
                    var rib = Path()
                    rib.move(to: p(CGFloat(i) / 11, 0.72)); rib.addLine(to: p(CGFloat(i) / 11, 0.94))
                    context.stroke(rib, with: .color(dark.opacity(0.22)), lineWidth: line)
                }
                context.fill(Path(ellipseIn: CGRect(x: w * 0.5 - h * 0.16, y: 0, width: h * 0.32, height: h * 0.32)), with: shade(.white, Color(red: 0.8, green: 0.82, blue: 0.96), to: 0.4))

            case .flower:
                var band = Path()
                band.move(to: p(0.04, 0.62)); band.addQuadCurve(to: p(0.96, 0.62), control: p(0.5, 0.86))
                context.stroke(band, with: .color(Color(red: 0.36, green: 0.62, blue: 0.3)), style: StrokeStyle(lineWidth: h * 0.16, lineCap: .round))
                let tints: [Color] = [.pink, Color(red: 1, green: 0.75, blue: 0.2), Color(red: 0.62, green: 0.5, blue: 0.95), Color(red: 1, green: 0.55, blue: 0.4), .pink]
                for (i, tint) in tints.enumerated() {
                    let x = 0.1 + CGFloat(i) * 0.2, y = 0.5 + 0.13 * sin(CGFloat(i) / 4 * .pi), r = h * (i == 2 ? 0.27 : 0.23)
                    for petal in 0..<5 {
                        let a = Double(petal) / 5 * 2 * .pi - .pi / 2
                        context.fill(Path(ellipseIn: CGRect(x: x * w + cos(a) * r - r * 0.62, y: y * h + sin(a) * r - r * 0.62, width: r * 1.24, height: r * 1.24)), with: .color(tint.opacity(0.92)))
                    }
                    context.fill(Path(ellipseIn: CGRect(x: x * w - r * 0.5, y: y * h - r * 0.5, width: r, height: r)), with: .color(Color(red: 1, green: 0.95, blue: 0.7)))
                }

            case .scarf:
                let light = Color(red: 0.98, green: 0.52, blue: 0.36), dark = Color(red: 0.85, green: 0.30, blue: 0.22)
                var tail = Path()
                tail.move(to: p(0.56, 0.3)); tail.addLine(to: p(0.80, 0.34)); tail.addLine(to: p(0.84, 0.94)); tail.addLine(to: p(0.60, 0.97)); tail.closeSubpath()
                context.fill(tail, with: shade(light, dark))
                for i in 0..<4 {
                    var fringe = Path()
                    fringe.move(to: p(0.625 + CGFloat(i) * 0.06, 0.94)); fringe.addLine(to: p(0.63 + CGFloat(i) * 0.06, 1))
                    context.stroke(fringe, with: .color(dark), style: StrokeStyle(lineWidth: line * 1.4, lineCap: .round))
                }
                for y in [0.62, 0.78] { context.fill(Path(box(0.59, y, 0.24, 0.07)), with: .color(.white.opacity(0.75))) }
                var wrap = Path()
                wrap.move(to: p(0.02, 0.14))
                wrap.addQuadCurve(to: p(0.98, 0.14), control: p(0.5, 0.36))
                wrap.addQuadCurve(to: p(0.94, 0.44), control: p(1.03, 0.3))
                wrap.addQuadCurve(to: p(0.06, 0.44), control: p(0.5, 0.7))
                wrap.addQuadCurve(to: p(0.02, 0.14), control: p(-0.03, 0.3))
                context.fill(wrap, with: shade(light, dark, to: 0.7))
                for x in [0.18, 0.34, 0.5, 0.66, 0.82] {
                    var knit = Path()
                    let dip = 0.11 * sin(x * .pi)
                    knit.move(to: p(x, 0.2 + dip)); knit.addLine(to: p(x + 0.02, 0.42 + dip))
                    context.stroke(knit, with: .color(.white.opacity(0.4)), style: StrokeStyle(lineWidth: line * 1.4, lineCap: .round))
                }

            case .crown:
                let light = Color(red: 1, green: 0.86, blue: 0.36), dark = Color(red: 0.90, green: 0.60, blue: 0.10)
                var crown = Path()
                crown.move(to: p(0.06, 0.96))
                for (x, y) in [(0.01, 0.26), (0.27, 0.56), (0.5, 0.1), (0.73, 0.56), (0.99, 0.26), (0.94, 0.96)] { crown.addLine(to: p(x, y)) }
                crown.closeSubpath()
                context.fill(crown, with: shade(light, dark))
                context.stroke(crown, with: .color(dark), style: StrokeStyle(lineWidth: line * 1.2, lineJoin: .round))
                context.fill(Path(roundedRect: box(0.05, 0.8, 0.9, 0.18), cornerRadius: h * 0.06), with: .color(dark.opacity(0.75)))
                for (x, y, r, tint) in [(0.02, 0.24, 0.055, Color.white), (0.98, 0.24, 0.055, .white), (0.5, 0.09, 0.07, .white),
                                        (0.5, 0.64, 0.075, Color(red: 0.88, green: 0.2, blue: 0.4)), (0.24, 0.72, 0.045, Color(red: 0.3, green: 0.6, blue: 0.95)), (0.76, 0.72, 0.045, Color(red: 0.3, green: 0.6, blue: 0.95))] {
                    context.fill(Path(ellipseIn: CGRect(x: x * w - r * w, y: y * h - r * w, width: r * w * 2, height: r * w * 2)), with: .color(tint))
                }

            case .party:
                var cone = Path()
                cone.move(to: p(0.5, 0.1)); cone.addLine(to: p(0.94, 0.94)); cone.addQuadCurve(to: p(0.06, 0.94), control: p(0.5, 1.05)); cone.closeSubpath()
                context.fill(cone, with: shade(Color(red: 0.36, green: 0.82, blue: 0.82), Color(red: 0.16, green: 0.56, blue: 0.72)))
                context.drawLayer { inner in
                    inner.clip(to: cone)
                    for i in 0..<4 {
                        var stripe = Path()
                        let y = 0.34 + CGFloat(i) * 0.22
                        stripe.move(to: p(-0.1, y + 0.12)); stripe.addLine(to: p(1.1, y - 0.14))
                        inner.stroke(stripe, with: .color([Color.white, .yellow, .pink, .white][i].opacity(0.9)), lineWidth: h * 0.06)
                    }
                }
                context.fill(Path(ellipseIn: CGRect(x: w * 0.5 - w * 0.17, y: 0, width: w * 0.34, height: w * 0.34)), with: .color(Color(red: 1, green: 0.8, blue: 0.25)))

            case .wizard:
                let light = Color(red: 0.46, green: 0.36, blue: 0.86), dark = Color(red: 0.24, green: 0.17, blue: 0.56)
                context.fill(Path(ellipseIn: box(0, 0.74, 1, 0.25)), with: .color(dark))
                var hat = Path()
                hat.move(to: p(0.2, 0.86))
                hat.addQuadCurve(to: p(0.60, 0.0), control: p(0.38, 0.38))
                hat.addQuadCurve(to: p(0.66, 0.2), control: p(0.55, 0.1))
                hat.addQuadCurve(to: p(0.80, 0.86), control: p(0.74, 0.5))
                hat.addQuadCurve(to: p(0.2, 0.86), control: p(0.5, 0.98))
                context.fill(hat, with: shade(light, dark))
                var band = Path()
                band.move(to: p(0.22, 0.79)); band.addQuadCurve(to: p(0.79, 0.79), control: p(0.5, 0.92))
                context.stroke(band, with: .color(Color(red: 1, green: 0.8, blue: 0.3)), lineWidth: h * 0.075)
                for (x, y, r) in [(0.5, 0.5, 0.07), (0.62, 0.66, 0.045), (0.36, 0.68, 0.04)] {
                    var star = Path()
                    for i in 0..<10 {
                        let a = Double(i) / 10 * 2 * .pi - .pi / 2, radius = (i.isMultiple(of: 2) ? r : r * 0.45) * w
                        let point = CGPoint(x: x * w + cos(a) * radius, y: y * h + sin(a) * radius)
                        if i == 0 { star.move(to: point) } else { star.addLine(to: point) }
                    }
                    star.closeSubpath()
                    context.fill(star, with: .color(Color(red: 1, green: 0.88, blue: 0.45)))
                }

            case .medal:
                for (side, tint) in [(-1.0, Color(red: 0.32, green: 0.42, blue: 0.9)), (1.0, Color(red: 0.42, green: 0.52, blue: 0.98))] {
                    var ribbon = Path()
                    ribbon.move(to: p(0.5 + side * 0.48, 0)); ribbon.addLine(to: p(0.5 + side * 0.2, 0))
                    ribbon.addLine(to: p(0.5 - side * 0.08, 0.5)); ribbon.addLine(to: p(0.5 + side * 0.14, 0.5)); ribbon.closeSubpath()
                    context.fill(ribbon, with: .color(tint))
                }
                let disc = CGRect(x: w * 0.12, y: h - w * 0.78, width: w * 0.76, height: w * 0.76)
                context.fill(Path(ellipseIn: disc), with: shade(Color(red: 1, green: 0.88, blue: 0.4), Color(red: 0.9, green: 0.6, blue: 0.12), from: 0.4))
                context.stroke(Path(ellipseIn: disc.insetBy(dx: w * 0.07, dy: w * 0.07)), with: .color(.white.opacity(0.7)), lineWidth: line * 1.3)
                context.draw(Text("1").font(.system(size: w * 0.42, weight: .heavy, design: .rounded)).foregroundColor(.white), at: CGPoint(x: disc.midX, y: disc.midY))

            case .halo:
                let ring = Path(ellipseIn: box(0.04, 0.12, 0.92, 0.76))
                context.stroke(ring, with: .color(Color(red: 1, green: 0.93, blue: 0.55).opacity(0.55)), lineWidth: h * 0.3)
                context.stroke(ring, with: shade(Color(red: 1, green: 0.92, blue: 0.5), Color(red: 1, green: 0.76, blue: 0.2)), lineWidth: h * 0.16)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Accessories on the classic drawn pets. `lift` moves it up for taller pets.
struct PetAccessoryView: View {
    let accessory: PetAccessory
    let size: CGFloat
    var lift: CGFloat = 0

    var body: some View {
        PetOutfit(accessory: accessory, art: .of("Classic"), size: size)
            .offset(y: accessory.slot == .head || accessory == .halo ? -size * lift : 0)
    }
}
