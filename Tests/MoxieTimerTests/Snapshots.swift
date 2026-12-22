import AppKit
import SwiftUI
import XCTest
@testable import MoxieTimer

/// Draws views to PNGs so layouts can be looked at. Opt in with MOXIE_SNAPSHOTS=/absolute/output/path. Sample data only.
@MainActor struct Snapshots {
    let directory: URL
    let model: AppModel

    init(_ model: AppModel) throws {
        guard let destination = ProcessInfo.processInfo.environment["MOXIE_SNAPSHOTS"] else {
            throw XCTSkip("Set MOXIE_SNAPSHOTS to capture local widget layouts")
        }
        directory = URL(fileURLWithPath: destination, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.model = model
        model.settings.petUseAI = false
        model.settings.prompts.preset(.text)
        model.ui.displaySize = CGSize(width: 1280, height: 800)
    }

    func draw<V: View>(_ view: V, _ name: String, background: Color = .white, settle time: TimeInterval = 0.25) throws {
        _ = NSApplication.shared
        let panel = FloatingPanel()
        let host = NSHostingView(rootView: AnyView(view.background(background).environment(\.colorScheme, .light).widgetEnvironment(model)))
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        for _ in 0..<2 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: .now.addingTimeInterval(time / 2))
        }
        panel.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
        panel.contentView = nil
    }
}
