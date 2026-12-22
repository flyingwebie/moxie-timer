import SwiftUI

/// Where things are on each pet's picture, as fractions of its square: eyes for blinking, head and neck for clothes.
struct PetArt {
    var eyes: [CGPoint] = []
    var eyeSize = CGSize(width: 0.085, height: 0.09)
    /// Fur around the eyes, used for the eyelids.
    var lid = Color.clear
    var headTop = CGPoint(x: 0.5, y: 0.2)
    var headWidth: CGFloat = 0.42
    var neck = CGPoint(x: 0.5, y: 0.63)
    var neckWidth: CGFloat = 0.42
    var face = CGPoint(x: 0.5, y: 0.45)
    var eyeGap: CGFloat = 0.26
    /// How far the head leans, in degrees. Clothes lean with it.
    var tilt: Double = 0
    var motion = PetMotion.Style.bouncy

    static func of(_ name: String) -> PetArt { table[name] ?? PetArt() }

    private static let table: [String: PetArt] = [
        "Pip": PetArt(eyes: [CGPoint(x: 0.468, y: 0.470), CGPoint(x: 0.657, y: 0.374)], lid: Color(red: 0.90, green: 0.38, blue: 0.13),
                      headTop: CGPoint(x: 0.462, y: 0.265), headWidth: 0.36, neck: CGPoint(x: 0.535, y: 0.63), neckWidth: 0.34,
                      face: CGPoint(x: 0.565, y: 0.422), eyeGap: 0.215, tilt: -26, motion: .bouncy),
        "Work": PetArt(eyes: [CGPoint(x: 0.447, y: 0.507), CGPoint(x: 0.648, y: 0.505)], lid: Color(red: 0.93, green: 0.40, blue: 0.13),
                       headTop: CGPoint(x: 0.545, y: 0.145), headWidth: 0.42, neck: CGPoint(x: 0.53, y: 0.67), neckWidth: 0.36,
                       face: CGPoint(x: 0.548, y: 0.506), eyeGap: 0.2, motion: .bouncy),
        "Win": PetArt(headTop: CGPoint(x: 0.49, y: 0.16), headWidth: 0.38, neck: CGPoint(x: 0.49, y: 0.56), neckWidth: 0.3,
                      face: CGPoint(x: 0.49, y: 0.345), eyeGap: 0.24, tilt: 5, motion: .bouncy),
        "Bud": PetArt(eyes: [CGPoint(x: 0.418, y: 0.603), CGPoint(x: 0.684, y: 0.597)], lid: Color(red: 0.30, green: 0.74, blue: 0.62),
                      headTop: CGPoint(x: 0.535, y: 0.36), headWidth: 0.34, neck: CGPoint(x: 0.53, y: 0.80), neckWidth: 0.46,
                      face: CGPoint(x: 0.55, y: 0.6), eyeGap: 0.266, motion: .jelly),
        "Luna": PetArt(eyes: [CGPoint(x: 0.402, y: 0.463), CGPoint(x: 0.662, y: 0.463)], lid: Color(red: 0.91, green: 0.84, blue: 0.77),
                       headTop: CGPoint(x: 0.533, y: 0.225), headWidth: 0.4, neck: CGPoint(x: 0.533, y: 0.65), neckWidth: 0.5,
                       face: CGPoint(x: 0.532, y: 0.463), eyeGap: 0.26, motion: .curious),
        "Mochi": PetArt(eyes: [CGPoint(x: 0.349, y: 0.426), CGPoint(x: 0.616, y: 0.427)], lid: Color(red: 0.24, green: 0.23, blue: 0.24),
                        headTop: CGPoint(x: 0.485, y: 0.205), headWidth: 0.38, neck: CGPoint(x: 0.5, y: 0.65), neckWidth: 0.38,
                        face: CGPoint(x: 0.483, y: 0.427), eyeGap: 0.267, motion: .stretchy),
        "Zig": PetArt(eyes: [CGPoint(x: 0.459, y: 0.345), CGPoint(x: 0.698, y: 0.329)], lid: Color(red: 0.36, green: 0.62, blue: 0.88),
                      headTop: CGPoint(x: 0.505, y: 0.15), headWidth: 0.34, neck: CGPoint(x: 0.55, y: 0.535), neckWidth: 0.32,
                      face: CGPoint(x: 0.578, y: 0.337), eyeGap: 0.24, tilt: -4, motion: .stomper),
        "Boo": PetArt(eyes: [CGPoint(x: 0.359, y: 0.388), CGPoint(x: 0.586, y: 0.433)], lid: Color(red: 0.93, green: 0.86, blue: 0.79),
                      headTop: CGPoint(x: 0.50, y: 0.125), headWidth: 0.4, neck: CGPoint(x: 0.435, y: 0.62), neckWidth: 0.44,
                      face: CGPoint(x: 0.472, y: 0.41), eyeGap: 0.231, tilt: 11, motion: .floaty),
        "Byte": PetArt(eyes: [CGPoint(x: 0.379, y: 0.420), CGPoint(x: 0.603, y: 0.420)], eyeSize: CGSize(width: 0.125, height: 0.085),
                       lid: Color(red: 0.155, green: 0.155, blue: 0.27),
                       headTop: CGPoint(x: 0.493, y: 0.245), headWidth: 0.42, neck: CGPoint(x: 0.493, y: 0.665), neckWidth: 0.32,
                       face: CGPoint(x: 0.491, y: 0.42), eyeGap: 0.224, motion: .robot),
        /// The classic drawn pets share one round shape.
        "Classic": PetArt(headTop: CGPoint(x: 0.5, y: 0.13), headWidth: 0.44, neck: CGPoint(x: 0.5, y: 0.78), neckWidth: 0.5,
                          face: CGPoint(x: 0.5, y: 0.47), eyeGap: 0.3),
    ]
}

/// How a pet moves. Everything repeats every `loop` seconds, so it can run as one endless animation.
enum PetMotion {
    enum Style { case bouncy, jelly, curious, stretchy, stomper, floaty, robot }
    enum Mode: Equatable { case still, idle, work, talk, cheer, sleep, worried }

    struct Pose: Equatable {
        /// Fractions of the pet's size.
        var x = 0.0, y = 0.0
        var degrees = 0.0
        /// Leaning with the feet planted.
        var lean = 0.0
        /// Extra height; the width shrinks to match, like a soft toy.
        var stretch = 0.0

        /// Around the bottom centre, where the feet are.
        func transform(size: CGFloat) -> CGAffineTransform {
            CGAffineTransform(translationX: x * size, y: y * size)
                .rotated(by: degrees * .pi / 180)
                .leaning(lean)
                .scaledBy(x: 1 - stretch * 0.7, y: 1 + stretch)
        }
    }

    static let loop = 8.0

    static func pose(_ mode: Mode, style: Style, at time: Double) -> Pose {
        let t = time.truncatingRemainder(dividingBy: loop)
        /// A wave that fits the loop a whole number of times.
        func wave(_ cycles: Double, _ shift: Double = 0) -> Double { sin((t / loop * cycles + shift) * 2 * .pi) }
        /// 0…1…0 between two moments, for one-off moves.
        func bump(_ from: Double, _ to: Double) -> Double {
            guard t > from, t < to else { return 0 }
            return sin((t - from) / (to - from) * .pi)
        }
        /// 0…1, eased in and out, and held in between.
        func hold(_ from: Double, _ to: Double, ease: Double = 0.45) -> Double {
            func smooth(_ x: Double) -> Double { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }
            return smooth((t - from) / ease) * (1 - smooth((t - to + ease) / ease))
        }
        func hop(_ from: Double, height: Double, into pose: inout Pose) {
            let up = bump(from, from + 0.42)
            pose.y -= height * up
            pose.stretch += 0.05 * up - 0.06 * (bump(from - 0.16, from + 0.02) + bump(from + 0.4, from + 0.62))
        }

        var pose = Pose()
        switch mode {
        case .still: return pose
        case .idle:
            pose.stretch = 0.018 * wave(3)
            switch style {
            case .bouncy:
                pose.lean = 0.035 * wave(2)
                pose.degrees = 2.2 * wave(1, 0.1)
                hop(5.2, height: 0.07, into: &pose)
                hop(5.8, height: 0.045, into: &pose)
            case .jelly:
                pose.stretch = 0.035 * wave(4)
                pose.lean = 0.06 * wave(2, 0.2)
                pose.degrees = 1.2 * wave(2)
                hop(3.1, height: 0.04, into: &pose)
            case .curious:
                // Owls look: tilt one way, wait, tilt the other way.
                pose.degrees = -7 * hold(1.2, 3.0) + 7 * hold(4.4, 6.1)
                pose.lean = 0.02 * wave(2)
                hop(6.8, height: 0.04, into: &pose)
            case .stretchy:
                pose.lean = 0.03 * wave(2)
                pose.degrees = 1.5 * wave(1)
                pose.stretch += 0.07 * hold(4.2, 5.7, ease: 0.6)
            case .stomper:
                pose.degrees = 3.4 * wave(4) * hold(0.4, 4.4, ease: 0.8)
                pose.lean = 0.02 * wave(2)
                hop(5.6, height: 0.09, into: &pose)
            case .floaty:
                pose.y = -0.035 + 0.035 * wave(2)
                pose.x = 0.018 * wave(1)
                pose.degrees = 4 * wave(1, 0.25)
                pose.lean = 0.04 * wave(2, 0.4)
            case .robot:
                pose.stretch = 0.008 * wave(4)
                // Quick, square moves.
                pose.degrees = 3 * hold(1, 2.4, ease: 0.14) - 3 * hold(2.7, 4.1, ease: 0.14)
                pose.y = -0.02 * (bump(5, 5.2) + bump(5.35, 5.55) + bump(5.7, 5.9))
            }
        case .work:
            // Busy little nods, like typing.
            pose.stretch = 0.012 * wave(20) * hold(0.2, 5.8) + 0.015 * wave(2)
            pose.lean = 0.02 * wave(2)
            pose.degrees = 1.4 * wave(1)
            if style == .floaty { pose.y = -0.025 + 0.025 * wave(2) }
        case .talk:
            pose.stretch = 0.035 * abs(wave(9)) - 0.01
            pose.y = -0.018 * abs(wave(9))
            pose.degrees = 2.8 * wave(5)
            pose.lean = 0.025 * wave(3)
        case .cheer:
            let jump = abs(wave(5))
            pose.y = -0.13 * jump
            pose.stretch = 0.06 * jump - 0.045 * (1 - jump)
            pose.degrees = 6 * wave(5, 0.25)
        case .sleep:
            pose.stretch = 0.03 * wave(2) - 0.03
            pose.degrees = 4 + wave(2)
        case .worried:
            pose.x = 0.008 * wave(48) * (hold(0.8, 2.2) + hold(4.8, 6.2))
            pose.lean = 0.03 * wave(4)
            pose.stretch = 0.02 * wave(6) - 0.015
        }
        return pose
    }

    /// When the eyes are shut during the loop, as (start, length).
    static let blinks: [(at: Double, length: Double)] = [(1.05, 0.14), (3.9, 0.13), (4.16, 0.12), (6.55, 0.15)]
}

private extension CGAffineTransform {
    /// Shears around the origin: the top moves, the bottom stays.
    func leaning(_ amount: Double) -> CGAffineTransform {
        CGAffineTransform(a: 1, b: 0, c: -amount, d: 1, tx: 0, ty: 0).concatenating(self)
    }
}
