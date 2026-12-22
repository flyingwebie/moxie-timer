import SwiftUI
import XCTest
@testable import MoxieTimer

@MainActor final class CompanionViewTests: MoxieTestCase {
    /// The loop must end where it started, or the pet would jump every few seconds.
    func testEveryPetMovesAndLoopsCleanly() {
        for name in PetPortrait.names + ["Classic"] {
            let style = PetArt.of(name).motion
            for mode in [PetMotion.Mode.idle, .work, .talk, .cheer, .sleep, .worried] {
                let first = PetMotion.pose(mode, style: style, at: 0), last = PetMotion.pose(mode, style: style, at: PetMotion.loop)
                XCTAssertEqual(first.x, last.x, accuracy: 0.004, "\(name) \(mode)")
                XCTAssertEqual(first.y, last.y, accuracy: 0.004, "\(name) \(mode)")
                XCTAssertEqual(first.degrees, last.degrees, accuracy: 0.4, "\(name) \(mode)")
                XCTAssertEqual(first.stretch, last.stretch, accuracy: 0.01, "\(name) \(mode)")
                let poses = stride(from: 0.0, to: PetMotion.loop, by: 0.1).map { PetMotion.pose(mode, style: style, at: $0) }
                let moves = Set(poses.map { "\(Int($0.x * 1000)) \(Int($0.y * 1000)) \(Int($0.degrees * 10)) \(Int($0.stretch * 1000))" })
                XCTAssertGreaterThan(moves.count, 5, "\(name) stands still while \(mode)")
            }
            XCTAssertEqual(PetMotion.pose(.still, style: style, at: 1.3).y, PetMotion.pose(.still, style: style, at: 0).y)
        }
    }

    func testPetSheets() throws {
        let shots = try Snapshots(AppModel(skipKeychainForTesting: true))
        let pets = PetPortrait.names + ["Classic"]
        try shots.draw(VStack(spacing: 0) {
            ForEach(pets, id: \.self) { name in
                HStack(spacing: 0) {
                    Text(name).font(.caption).frame(width: 50)
                    ForEach(PetAccessory.allCases) { item in
                        PetPortrait(size: 92, preview: name, wearing: item, mode: .still).padding(10)
                    }
                }
            }
        }, "pets-outfits", background: Theme.lavender)
        try shots.draw(HStack(spacing: 0) {
            ForEach(pets, id: \.self) { PetPortrait(size: 170, preview: $0, wearing: $0 == "Byte" ? .medal : $0 == "Bud" ? .medal : .none, mode: .sleep).padding(8) }
            PetPortrait(size: 170, pose: "Work", mode: .sleep)
            PetPortrait(size: 170, pose: "Win", mode: .cheer)
        }, "pets-asleep", background: Theme.lavender)
        try shots.draw(HStack(spacing: 14) {
            ForEach(PetAccessory.allCases) { item in
                VStack { PetObject(accessory: item).frame(width: 74, height: 74); Text(item.title).font(.caption2) }
            }
        }.padding(), "wardrobe-objects")
    }
}
