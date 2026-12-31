import Foundation
import ShinModels
import ShinStore
import XCTest
@testable import SettingsUI

@MainActor
final class FakeTerminalAppearanceApplier: TerminalAppearanceApplying {
    private(set) var applied: [TerminalAppearance] = []
    func applyTerminalAppearance(_ appearance: TerminalAppearance) { applied.append(appearance) }
}

@MainActor
final class TerminalAppearanceModelTests: XCTestCase {
    private func makeModel(_ backend: InMemoryDefaultsBackend, _ applier: FakeTerminalAppearanceApplier)
        -> TerminalAppearanceSettingsModel
    {
        TerminalAppearanceSettingsModel(
            store: DefaultsTerminalAppearanceStore(store: DefaultsStore(backend: backend)), applier: applier)
    }

    func testPersistsClampedAppearanceAndReloads() async {
        let backend = InMemoryDefaultsBackend()
        let model = makeModel(backend, FakeTerminalAppearanceApplier())
        await model.load()
        XCTAssertEqual(model.current, TerminalAppearance())
        model.select(TerminalAppearance(fontFamily: .mesloLGS, fontSize: 48, cursorStyle: .bar, cursorBlink: false))
        await model.flush()

        let reread = makeModel(backend, FakeTerminalAppearanceApplier())
        await reread.load()
        XCTAssertEqual(reread.current, TerminalAppearance(fontFamily: .mesloLGS, fontSize: 24, cursorStyle: .bar, cursorBlink: false))
        XCTAssertEqual(DefaultsTerminalAppearanceStore.key.name, "shinphony.terminalAppearance.v1")
    }

    func testApplierCalledExactlyOncePerChange() async {
        let applier = FakeTerminalAppearanceApplier()
        let model = makeModel(InMemoryDefaultsBackend(), applier)
        await model.load()
        XCTAssertTrue(applier.applied.isEmpty, "loading applies nothing")
        model.setFont(.hack)
        model.stepFontSize(up: true)
        model.setCursorStyle(.underline)
        model.setCursorBlink(false)
        XCTAssertEqual(applier.applied.map(\.fontFamily), [.hack, .hack, .hack, .hack])
        XCTAssertEqual(applier.applied.map(\.fontSize), [13, 13.5, 13.5, 13.5])
        XCTAssertEqual(applier.applied.last, TerminalAppearance(fontFamily: .hack, fontSize: 13.5, cursorStyle: .underline, cursorBlink: false))
    }

    func testReselectingTheSameValueDoesNotApply() async {
        let applier = FakeTerminalAppearanceApplier()
        let model = makeModel(InMemoryDefaultsBackend(), applier)
        await model.load()
        XCTAssertFalse(model.setFont(.jetBrainsMono))
        XCTAssertFalse(model.setCursorStyle(.block))
        XCTAssertFalse(model.setCursorBlink(true))
        XCTAssertFalse(model.setFontSize(13.1))
        model.setFontSize(24)
        XCTAssertFalse(model.stepFontSize(up: true), "already at the maximum")
        XCTAssertEqual(applier.applied.count, 1)
    }

    func testFontListIsExactlyTheBundledFontFiles() throws {
        let resources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("TerminalRenderer/Sources/TerminalRenderer/Fonts/Resources")
        let files = try FileManager.default.contentsOfDirectory(atPath: resources.path)
            .filter { $0.hasSuffix(".ttf") }.map { String($0.dropLast(4)) }
        XCTAssertEqual(Set(files), Set(TerminalFontPickerModel.fonts.map(\.resourceName)))
        XCTAssertEqual(TerminalFontPickerModel.fonts.count, files.count)
        XCTAssertEqual(TerminalFontPickerModel.sampleLine, "~/src ❯ git status  ✓ λ")
    }
}
