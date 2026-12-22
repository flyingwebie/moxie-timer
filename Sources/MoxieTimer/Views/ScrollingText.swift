import SwiftUI

/// One line of text. When it doesn't fit, it glides sideways like a song title in a music player:
/// it rests so the start can be read, goes round once, and rests again.
struct ScrollingText: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var textWidth: CGFloat = 0
    @State private var room: CGFloat = 0
    @State private var offset: CGFloat = 0
    @State private var gliding = false

    /// Space between the end of the text and its next beginning.
    static let gap: CGFloat = 40
    /// Points per second: slow enough to read along.
    static let speed: CGFloat = 34
    static let rest: TimeInterval = 1.8

    init(_ text: String) { self.text = text }

    static func overflows(text: CGFloat, room: CGFloat) -> Bool { room > 0 && text > room + 0.5 }
    static func lap(text: CGFloat) -> TimeInterval { (text + gap) / speed }

    private var scrolls: Bool { !still && Self.overflows(text: textWidth, room: room) }

    var body: some View {
        // This copy decides the size. With "Reduce motion" on it's also the one you read, on two lines.
        Text(text).lineLimit(still ? 2 : 1).multilineTextAlignment(.leading)
            .opacity(scrolls ? 0 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { room = $0 }
            .background(alignment: .leading) {
                Text(text).lineLimit(1).fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { textWidth = $0 }
            }
            .overlay(alignment: .leading) {
                if scrolls {
                    HStack(spacing: Self.gap) { Text(text); Text(text) }
                        .lineLimit(1).fixedSize()
                        .offset(x: offset)
                        .frame(width: room, alignment: .leading)
                        .mask { edges }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .task(id: scrolls ? "\(textWidth.rounded())|\(text)" : "") { await glide() }
    }

    /// Soft edges instead of letters cut in half. The left one only while the text is moving.
    private var edges: some View {
        let fade = min(0.25, 14 / max(room, 1))
        return LinearGradient(stops: [
            .init(color: .black.opacity(gliding ? 0 : 1), location: 0), .init(color: .black, location: fade),
            .init(color: .black, location: 1 - fade), .init(color: .clear, location: 1),
        ], startPoint: .leading, endPoint: .trailing)
    }

    /// Nothing is redrawn while the text rests.
    private func glide() async {
        jumpToStart()
        guard scrolls else { return }
        let lap = Self.lap(text: textWidth)
        while true {
            guard await wait(Self.rest) else { return }
            withAnimation(.easeOut(duration: 0.25)) { gliding = true }
            withAnimation(.linear(duration: lap)) { offset = -(textWidth + Self.gap) }
            guard await wait(lap + 0.05) else { return }
            // The second copy is now exactly where the first one started, so nobody sees this jump.
            jumpToStart()
        }
    }

    private func jumpToStart() {
        var instantly = Transaction()
        instantly.disablesAnimations = true
        withTransaction(instantly) { offset = 0; gliding = false }
    }

    private func wait(_ seconds: TimeInterval) async -> Bool {
        do { try await Task.sleep(for: .seconds(seconds)); return true } catch { return false }
    }
}
