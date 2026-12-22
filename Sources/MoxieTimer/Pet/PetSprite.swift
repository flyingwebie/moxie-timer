import AppKit
import SwiftUI

/// A pet picture that breathes, sways, hops and blinks. The loop runs in Core Animation, outside the app's own
/// drawing, because the bar is on screen all day.
struct PetSprite: NSViewRepresentable {
    let name: String
    let image: NSImage
    let size: CGFloat
    var mode = PetMotion.Mode.idle
    var accessory = PetAccessory.none

    func makeNSView(context: Context) -> PetSpriteView { PetSpriteView() }

    func updateNSView(_ view: PetSpriteView, context: Context) {
        view.show(name: name, image: image, size: size, mode: mode, accessory: accessory)
    }
}

final class PetSpriteView: NSView {
    private struct Look: Equatable {
        var name: String, size: CGFloat, accessory: PetAccessory
    }

    /// Everything that moves together; its anchor is where the feet are.
    private let body = CALayer()
    private let picture = CALayer()
    private let clothes = CALayer()
    private let lids = CALayer()
    private var look: Look?
    private(set) var mode = PetMotion.Mode.still

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        body.anchorPoint = CGPoint(x: 0.5, y: 1)
        picture.contentsGravity = .resizeAspect
        picture.minificationFilter = .trilinear
        clothes.contentsGravity = .resizeAspect
        [picture, lids, clothes].forEach(body.addSublayer)
        layer?.addSublayer(body)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    /// The bar and the buttons around the pet handle the mouse.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(name: String, image: NSImage, size: CGFloat, mode: PetMotion.Mode, accessory: PetAccessory) {
        let new = Look(name: name, size: size, accessory: accessory)
        let changedLook = new != look
        if changedLook {
            look = new
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            draw(new, image: image)
            CATransaction.commit()
        }
        if changedLook || mode != self.mode {
            self.mode = mode
            animate()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Core Animation drops animations when a layer leaves the screen.
        if window != nil { animate() }
    }

    private func draw(_ look: Look, image: NSImage) {
        let size = look.size, scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let art = PetArt.of(look.name)
        let square = CGRect(x: 0, y: 0, width: size, height: size)
        body.bounds = square
        body.position = CGPoint(x: size / 2, y: size)
        picture.frame = square
        picture.contents = image
        picture.contentsScale = scale

        lids.frame = square
        lids.sublayers = nil
        for (index, eye) in art.eyes.enumerated() {
            let width = art.eyeSize.width * size, height = art.eyeSize.height * size
            let lid = CAShapeLayer()
            lid.frame = CGRect(x: eye.x * size - width / 2, y: eye.y * size - height / 2, width: width, height: height)
            lid.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: width, height: height), transform: nil)
            lid.fillColor = NSColor(art.lid).cgColor
            lid.setAffineTransform(CGAffineTransform(rotationAngle: art.tilt * .pi / 180))
            if look.name != "Byte" {
                let lash = CAShapeLayer()
                let curve = CGMutablePath()
                curve.move(to: CGPoint(x: width * 0.08, y: height * 0.5))
                curve.addQuadCurve(to: CGPoint(x: width * 0.92, y: height * 0.5), control: CGPoint(x: width * 0.5, y: height * 0.98))
                lash.path = curve
                lash.fillColor = nil
                lash.strokeColor = CGColor(red: 0.09, green: 0.06, blue: 0.07, alpha: 1)
                lash.lineWidth = max(0.8, size * 0.014)
                lash.lineCap = .round
                lid.addSublayer(lash)
            }
            lid.name = "eye\(index)"
            lids.addSublayer(lid)
        }

        clothes.frame = square.insetBy(dx: -size * PetOutfit.margin, dy: -size * PetOutfit.margin)
        clothes.contents = PetOutfit.image(look.accessory, on: look.name, size: size, scale: scale)
        clothes.contentsScale = scale
    }

    private func animate() {
        body.removeAllAnimations()
        lids.removeAllAnimations()
        guard let look else { return }
        let style = PetArt.of(look.name).motion
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body.setAffineTransform(PetMotion.pose(mode, style: style, at: 0).transform(size: look.size))
        lids.opacity = mode == .sleep ? 1 : 0
        CATransaction.commit()
        guard mode != .still else { return }

        let steps = 200
        let sway = CAKeyframeAnimation(keyPath: "transform")
        sway.values = (0...steps).map { step -> NSValue in
            let pose = PetMotion.pose(mode, style: style, at: Double(step % steps) / Double(steps) * PetMotion.loop)
            return NSValue(caTransform3D: CATransform3DMakeAffineTransform(pose.transform(size: look.size)))
        }
        repeatForever(sway, small: look.size < 60)
        body.add(sway, forKey: "sway")

        guard mode != .sleep, mode != .cheer else { return }
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.calculationMode = .discrete
        var times: [NSNumber] = [0], values: [Float] = [0]
        for moment in PetMotion.blinks {
            times += [NSNumber(value: moment.at / PetMotion.loop), NSNumber(value: (moment.at + moment.length) / PetMotion.loop)]
            values += [1, 0]
        }
        // Discrete keyframes need one more time than values.
        blink.keyTimes = times + [1]
        blink.values = values
        repeatForever(blink, small: true)
        lids.add(blink, forKey: "blink")
    }

    private func repeatForever(_ animation: CAAnimation, small: Bool) {
        animation.duration = PetMotion.loop
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        // A small pet in the bar doesn't need 120 frames a second.
        animation.preferredFrameRateRange = small ? CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
            : CAFrameRateRange(minimum: 20, maximum: 60, preferred: 40)
    }
}
