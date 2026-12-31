import Foundation
import ShinModels
import ShinStore
import XCTest
@testable import SettingsUI

@MainActor
final class FakeThemeApplier: ThemeApplying {
    private(set) var applied: [AppColorMode] = []
    func applyAppearance(_ mode: AppColorMode) { applied.append(mode) }
}

@MainActor
final class AppearanceAndLicenceTests: XCTestCase {
    private func makeModel(
        backend: InMemoryDefaultsBackend,
        applier: FakeThemeApplier
    ) -> AppearanceSettingsModel {
        AppearanceSettingsModel(store: DefaultsAppearanceStore(store: DefaultsStore(backend: backend)), applier: applier)
    }

    private func roundTrip(_ mode: AppColorMode) async {
        let backend = InMemoryDefaultsBackend()
        let applier = FakeThemeApplier()
        let model = makeModel(backend: backend, applier: applier)
        await model.load()
        _ = model.select(mode == .dark ? .light : .dark)
        await model.flush()
        let changed = model.select(mode)
        XCTAssertTrue(changed)
        await model.flush()

        let reread = makeModel(backend: backend, applier: FakeThemeApplier())
        await reread.load()
        XCTAssertEqual(reread.current, mode)
    }

    func testAppearancePersistsAndRoundTripsSystem() async {
        await roundTrip(.system)
    }

    func testAppearancePersistsAndRoundTripsDark() async {
        await roundTrip(.dark)
    }

    func testAppearancePersistsAndRoundTripsLight() async {
        await roundTrip(.light)
    }

    func testThemeSwitchReachesFakeOncePerChange() async {
        let backend = InMemoryDefaultsBackend()
        let applier = FakeThemeApplier()
        let model = makeModel(backend: backend, applier: applier)
        await model.load()
        XCTAssertTrue(applier.applied.isEmpty)
        _ = model.select(.dark)
        XCTAssertEqual(applier.applied, [.dark])
        _ = model.select(.light)
        XCTAssertEqual(applier.applied, [.dark, .light])
    }

    func testSelectSameAppearanceDoesNotApply() async {
        let applier = FakeThemeApplier()
        let model = makeModel(backend: InMemoryDefaultsBackend(), applier: applier)
        await model.load()
        let changed = model.select(.system)
        XCTAssertFalse(changed)
        XCTAssertTrue(applier.applied.isEmpty)
    }

    func testAppearanceOptionsAreSystemDarkLightOnly() {
        XCTAssertEqual(SettingsAppearanceOption.allCases.map(\.mode), [.system, .dark, .light])
        XCTAssertEqual(SettingsAppearanceOption.allCases.map(\.title), ["System", "Dark", "Light"])
    }

    func testDefaultsAppearanceStoreFallsBackToSystemWhenAbsentOrGarbage() async {
        let absent = DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend()))
        let loadedAbsent = await absent.loadAppearance()
        XCTAssertEqual(loadedAbsent, .system)

        let store = DefaultsStore(backend: InMemoryDefaultsBackend(values: [
            "flutter.shinphony.appColorMode.v1": .string("plaid")
        ]))
        let garbage = DefaultsAppearanceStore(store: store)
        let loadedGarbage = await garbage.loadAppearance()
        XCTAssertEqual(loadedGarbage, .system)
    }

    private func packagesDir() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func thirdPartyNames() throws -> Set<String> {
        var names = Set<String>()
        let packages = packagesDir()
        let sshLicense = try String(contentsOf: packages.appendingPathComponent("ShinSSH/Vendor/LICENSE.txt"), encoding: .utf8)
        for match in sshLicense.matches(of: /(?m)^([A-Za-z0-9_.-]+) \d[^\n]*\([^)]+\)$/) {
            names.insert(String(match.1))
        }
        let nativeIOS = packages.deletingLastPathComponent()
        let ghostty = try String(contentsOf: nativeIOS.appendingPathComponent("../native/ghostty_vt/LICENSE.txt"), encoding: .utf8)
        for match in ghostty.matches(of: /(?m)^===== (.+?) =====$/) {
            names.insert(String(match.1).split(separator: " ").first.map(String.init) ?? "")
        }
        let cmarkdownReadme = packages.appendingPathComponent("ShinMarkdown/Sources/CMarkdown/README.md")
        if let readme = try? String(contentsOf: cmarkdownReadme, encoding: .utf8),
           let firstLine = readme.split(separator: "\n", maxSplits: 1).first,
           let library = firstLine.split(separator: ",", maxSplits: 1).first {
            names.insert(library.trimmingCharacters(in: .whitespaces))
        }
        let cmermaidManifest = packages.appendingPathComponent("ShinMarkdown/Sources/CMermaid/UPSTREAM.json")
        if FileManager.default.fileExists(atPath: cmermaidManifest.path) {
            names.insert("CMermaid")
        }
        for fontName in [
            "FiraCode Nerd Font",
            "Hack Nerd Font",
            "JetBrains Mono Nerd Font",
            "MesloLGS Nerd Font",
        ] {
            names.insert(fontName)
        }
        names.remove("")
        let resolvedCandidates = [
            nativeIOS.appendingPathComponent("Package.resolved"),
            nativeIOS.appendingPathComponent("Shinphony.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"),
            nativeIOS.appendingPathComponent("App/Shinphony.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
        ]
        for url in resolvedCandidates where FileManager.default.fileExists(atPath: url.path) {
            struct Resolved: Decodable {
                struct Pin: Decodable { let identity: String; let location: String }
                let pins: [Pin]
            }
            let decoded = try JSONDecoder().decode(Resolved.self, from: Data(contentsOf: url))
            for pin in decoded.pins where pin.location.contains("://") {
                names.insert(pin.identity)
            }
        }
        return names
    }

    func testLicenceEntriesEqualThirdPartyDependencyCount() throws {
        let entries = LicenceCatalog.load()
        let expected = try thirdPartyNames()
        XCTAssertEqual(Set(entries.map(\.name)), expected)
        XCTAssertEqual(entries.count, expected.count)
    }

    func testNoLicenceEntryMatchesLocalPackageDirectory() throws {
        let localNames = Set(try FileManager.default.contentsOfDirectory(at: packagesDir(), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            .filter { $0.hasDirectoryPath }
            .map { $0.lastPathComponent.lowercased() })
        let entryNames = LicenceCatalog.load().map { $0.name.lowercased() }
        XCTAssertTrue(Set(entryNames).isDisjoint(with: localNames), entryNames.joined(separator: ","))
    }

    func testEveryLicenceRowHasNonEmptyText() {
        let entries = LicenceCatalog.load()
        XCTAssertFalse(entries.isEmpty)
        for entry in entries {
            XCTAssertFalse(entry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, entry.name)
            XCTAssertFalse(entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, entry.name)
        }
        XCTAssertEqual(Set(entries.map(\.name)).count, entries.count, "licence names must be unique")
    }

    func testLicenceCatalogIncludesVendoredCLibraries() {
        let names = LicenceCatalog.load().map { $0.name.lowercased() }
        XCTAssertTrue(names.contains { $0.contains("ghostty") }, names.joined(separator: ","))
        XCTAssertTrue(names.contains { $0.contains("libssh2") }, names.joined(separator: ","))
        XCTAssertTrue(names.contains { $0.contains("openssl") }, names.joined(separator: ","))
        XCTAssertTrue(names.contains { $0 == "md4c" }, names.joined(separator: ","))
        XCTAssertTrue(names.contains { $0 == "cmermaid" }, names.joined(separator: ","))
        XCTAssertTrue(names.contains { $0.contains("firacode") }, names.joined(separator: ","))
        XCTAssertTrue(names.contains { $0.contains("hack") }, names.joined(separator: ","))
        XCTAssertTrue(names.contains { $0.contains("jetbrains mono") }, names.joined(separator: ","))
        XCTAssertTrue(names.contains { $0.contains("meslolgs") }, names.joined(separator: ","))
    }
}
