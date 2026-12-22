import SwiftUI

/// A comic-book speech bubble: ink outline, hard shadow and a tail that points at whoever is talking.
struct ComicBubble<Content: View>: View {
    var tail = BubbleShape.Tail.none
    var tint = Theme.navy
    var padding: CGFloat = 14
    @ViewBuilder let content: Content

    var body: some View {
        let shape = BubbleShape(tail: tail)
        content
            .foregroundStyle(Theme.ink)
            .padding(padding)
            .background {
                ZStack {
                    shape.fill(Theme.ink.opacity(0.22)).offset(x: 3, y: 4)
                    shape.fill(.white)
                    Halftone(tint: tint).clipShape(shape)
                    shape.stroke(Theme.ink, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                }
            }
            .padding(tail.edge, tail.edge == [] ? 0 : BubbleShape.tailLength)
    }
}

/// Printed dots fading in from the bottom corner, like cheap comic paper.
private struct Halftone: View {
    let tint: Color
    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 6
            for row in 0..<8 {
                for column in 0..<16 {
                    let x = size.width - CGFloat(column) * step - (row.isMultiple(of: 2) ? 2 : 5), y = size.height - CGFloat(row) * step - 2
                    let strength = 1 - (CGFloat(column) / 16 + CGFloat(row) / 8)
                    guard strength > 0, x > 0, y > 0 else { continue }
                    let r = 1.9 * strength
                    context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(tint.opacity(0.28)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

struct BubbleShape: Shape {
    /// Which side the tail leaves from, and how far along that side (in points).
    enum Tail: Equatable {
        case none, top(CGFloat), leading(CGFloat), trailing(CGFloat), bottom(CGFloat)

        var edge: Edge.Set {
            switch self {
            case .none: return []
            case .top: return .top
            case .leading: return .leading
            case .trailing: return .trailing
            case .bottom: return .bottom
            }
        }
    }

    static let tailLength: CGFloat = 13
    var tail = Tail.none
    var radius: CGFloat = 18

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height / 2), reach = Self.tailLength, half: CGFloat = 8
        func along(_ value: CGFloat, _ length: CGFloat) -> CGFloat { min(max(value, r + half), max(r + half, length - r - half)) }
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        if case let .top(at) = tail {
            let x = rect.minX + along(at, rect.width)
            path.addLine(to: CGPoint(x: x - half, y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: x - half - 3, y: rect.minY - reach), control: CGPoint(x: x - half + 2, y: rect.minY - reach * 0.5))
            path.addQuadCurve(to: CGPoint(x: x + half, y: rect.minY), control: CGPoint(x: x + 1, y: rect.minY - reach * 0.6))
        }
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        if case let .trailing(at) = tail {
            let y = rect.minY + along(at, rect.height)
            path.addLine(to: CGPoint(x: rect.maxX, y: y - half))
            path.addQuadCurve(to: CGPoint(x: rect.maxX + reach, y: y + half + 3), control: CGPoint(x: rect.maxX + reach * 0.6, y: y - 1))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: y + half), control: CGPoint(x: rect.maxX + reach * 0.5, y: y + half - 2))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        if case let .bottom(at) = tail {
            let x = rect.minX + along(at, rect.width)
            path.addLine(to: CGPoint(x: x + half, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: x - half - 3, y: rect.maxY + reach), control: CGPoint(x: x + 1, y: rect.maxY + reach * 0.6))
            path.addQuadCurve(to: CGPoint(x: x - half, y: rect.maxY), control: CGPoint(x: x - half + 2, y: rect.maxY + reach * 0.5))
        }
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        if case let .leading(at) = tail {
            let y = rect.minY + along(at, rect.height)
            path.addLine(to: CGPoint(x: rect.minX, y: y + half))
            path.addQuadCurve(to: CGPoint(x: rect.minX - reach, y: y + half + 3), control: CGPoint(x: rect.minX - reach * 0.5, y: y + half - 2))
            path.addQuadCurve(to: CGPoint(x: rect.minX, y: y - half), control: CGPoint(x: rect.minX - reach * 0.6, y: y - 1))
        }
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// The pet standing next to its own speech bubble.
struct PetSays<Content: View>: View {
    var size: CGFloat = 84
    var tint = Theme.navy
    var width: CGFloat?
    var mode: PetMotion.Mode?
    /// `.top` for long messages, so the tail still leaves next to the pet's mouth.
    var alignment = VerticalAlignment.bottom
    @ViewBuilder let content: Content
    @Environment(AppSettings.self) private var settings

    var body: some View {
        HStack(alignment: alignment, spacing: 2) {
            if settings.petEnabled { PetPortrait(size: size, mode: mode) }
            ComicBubble(tail: settings.petEnabled ? .leading(size * 0.42) : .none, tint: tint) { content }
                .frame(width: width)
        }
    }
}

/// What a pet says, in comic lettering.
struct ComicText: View {
    let text: String
    var size: CGFloat = 14
    init(_ text: String, size: CGFloat = 14) { self.text = text; self.size = size }
    var body: some View {
        Text(text).font(.system(size: size, weight: .bold, design: .rounded)).foregroundStyle(Theme.ink)
            .fixedSize(horizontal: false, vertical: true)
    }
}
