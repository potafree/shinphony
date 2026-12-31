import Foundation
import XCTest
@testable import ShinL10n

/// #906 PR 2 (criterion 2.1), #952 PR 3: the three String Catalogs are complete in all eight languages (en, zh-Hans,
/// zh-Hant, ja, ko, de, fr, es), keep the same positional format specifiers in every language, and hold no key that
/// Swift (or Info.plist) does not use.
final class L10nCatalogCoverageTests: XCTestCase {
    private static let locales = ["en", "zh-Hans", "zh-Hant", "ja", "ko", "de", "fr", "es"]

    private var nativeRoot: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }

    private func catalog(_ relative: String) throws -> [String: [String: Any]] {
        let data = try Data(contentsOf: nativeRoot.appendingPathComponent(relative))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(json["strings"] as? [String: [String: Any]], relative)
    }

    /// Every `stringUnit` of `locale` in an entry, plural and device variations included.
    private func units(_ entry: [String: Any], locale: String) -> [(state: String?, value: String?)]? {
        guard let localizations = entry["localizations"] as? [String: Any],
              let localization = localizations[locale] as? [String: Any] else { return nil }
        var found: [(state: String?, value: String?)] = []
        func walk(_ node: [String: Any]) {
            if let unit = node["stringUnit"] as? [String: Any] {
                found.append((unit["state"] as? String, unit["value"] as? String))
            }
            for case let variants as [String: Any] in (node["variations"] as? [String: Any] ?? [:]).values {
                for case let variant as [String: Any] in variants.values { walk(variant) }
            }
        }
        walk(localization)
        return found
    }

    /// Format specifiers as sorted "position:length:conversion" strings; implicit positions count from 1.
    static func specifiers(_ value: String) -> [String] {
        let pattern = #"%(?:(\d+)\$)?[-+ #0']*\d*(?:\.\d+)?(hh|h|ll|l|q|z|t|j)?([@dDiuUxXoOfFeEgGcCsSp%])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let text = value as NSString
        var implicit = 0
        var result: [String] = []
        for match in regex.matches(in: value, range: NSRange(location: 0, length: text.length)) {
            func group(_ index: Int) -> String? {
                let range = match.range(at: index)
                return range.location == NSNotFound ? nil : text.substring(with: range)
            }
            let conversion = group(3) ?? ""
            if conversion == "%" { continue }
            let position: Int
            if let explicit = group(1).flatMap(Int.init) {
                position = explicit
            } else {
                implicit += 1
                position = implicit
            }
            let kind = "dDiuUxXoOc".contains(conversion) ? "int" : ("fFeEgG".contains(conversion) ? "float" : conversion)
            result.append("\(position):\(group(2) ?? ""):\(kind)")
        }
        return result.sorted()
    }

    private func swiftSources() throws -> String {
        var texts: [String] = []
        let manager = FileManager.default
        var roots = [nativeRoot.appendingPathComponent("App")]
        let packages = nativeRoot.appendingPathComponent("Packages")
        for name in try manager.contentsOfDirectory(atPath: packages.path).sorted() {
            roots.append(packages.appendingPathComponent(name).appendingPathComponent("Sources"))
        }
        for root in roots {
            guard let walker = manager.enumerator(at: root, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker {
                let parts = url.pathComponents
                if parts.contains(".build") || parts.contains("Tests") {
                    walker.skipDescendants()
                    continue
                }
                if url.pathExtension == "swift" { texts.append(try String(contentsOf: url, encoding: .utf8)) }
            }
        }
        return texts.joined(separator: "\n")
    }

    func testEveryCatalogKeyHasNonEmptyValuesInEightLocalesAndMatchingFormatSpecifiers() throws {
        let shin = try catalog("Packages/ShinL10n/Sources/ShinL10n/Resources/Localizable.xcstrings")
        let app = try catalog("App/Localizable.xcstrings")
        let infoPlist = try catalog("App/InfoPlist.xcstrings")
        var missing: [String] = []
        var empty: [String] = []
        var unreviewed: [String] = []
        var mismatched: [String] = []
        var checked = 0
        for (name, strings) in [("ShinL10n", shin), ("App", app), ("InfoPlist", infoPlist)] {
            for (key, entry) in strings.sorted(by: { $0.key < $1.key }) {
                var reference: [String]?
                for locale in Self.locales {
                    guard let found = units(entry, locale: locale), !found.isEmpty else {
                        missing.append("\(name) \(key) \(locale)")
                        continue
                    }
                    for unit in found {
                        checked += 1
                        if unit.state != "translated" { unreviewed.append("\(name) \(key) \(locale) \(unit.state ?? "nil")") }
                        guard let value = unit.value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                            empty.append("\(name) \(key) \(locale)")
                            continue
                        }
                        let specs = Self.specifiers(value)
                        if let reference, reference != specs {
                            mismatched.append("\(name) \(key) \(locale) \(specs) vs en \(reference)")
                        } else if reference == nil {
                            reference = specs
                        }
                    }
                }
            }
        }
        XCTAssertEqual(missing, [], "missing locales")
        XCTAssertEqual(empty, [], "empty or whitespace values")
        XCTAssertEqual(unreviewed, [], "needs_review / new states")
        XCTAssertEqual(mismatched, [], "format specifier parity")
        XCTAssertGreaterThanOrEqual(shin.count, 300, "PR 2 migrates the core UI into the ShinL10n catalog")
        XCTAssertEqual(checked, (shin.count + app.count + infoPlist.count) * Self.locales.count)

        let sources = try swiftSources()
        let call = try NSRegularExpression(pattern: #"ShinL10n\.tr(?:Format)?\(\s*"([^"\\]+)""#)
        let used = Set(call.matches(in: sources, range: NSRange(sources.startIndex..., in: sources)).compactMap {
            Range($0.range(at: 1), in: sources).map { String(sources[$0]) }
        })
        let orphans = shin.keys.filter { !used.contains($0) }
        XCTAssertEqual(orphans.sorted(), [], "ShinL10n keys no Swift accessor uses")
        let appOrphans = app.keys.filter { !sources.contains("\"\($0)\"") }
        XCTAssertEqual(appOrphans.sorted(), [], "App catalog keys unreferenced in Swift")
        let plistData = try Data(contentsOf: nativeRoot.appendingPathComponent("App/Info.plist"))
        let info = try XCTUnwrap(try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any])
        XCTAssertEqual(infoPlist.keys.filter { info[$0] == nil }.sorted(), [], "InfoPlist catalog keys absent from Info.plist")
    }

    /// #952 PR 3: a sentence (four or more English words) is never left as an English copy in a translated locale.
    /// Keys whose text is a proper noun, command or sample stay English on purpose and are listed here.
    /// Keys whose translation is legitimately identical to English in some locale (fr "Direct (UDP)" is French).
    static let englishOnPurpose: Set<String> = ["screen.transport.udp"]

    func testSentencesAreTranslatedNotCopiedFromEnglish() throws {
        let shin = try catalog("Packages/ShinL10n/Sources/ShinL10n/Resources/Localizable.xcstrings")
        let app = try catalog("App/Localizable.xcstrings")
        let infoPlist = try catalog("App/InfoPlist.xcstrings")
        let words = try NSRegularExpression(pattern: #"[A-Za-z]{2,}"#)
        var copied: [String] = []
        var sentences = 0
        for (name, strings) in [("ShinL10n", shin), ("App", app), ("InfoPlist", infoPlist)] {
            for (key, entry) in strings.sorted(by: { $0.key < $1.key }) where !Self.englishOnPurpose.contains(key) {
                guard let english = units(entry, locale: "en")?.first?.value else { continue }
                let count = words.numberOfMatches(in: english, range: NSRange(english.startIndex..., in: english))
                guard count >= 4 else { continue }
                sentences += 1
                for locale in Self.locales.dropFirst() where units(entry, locale: locale)?.first?.value == english {
                    copied.append("\(name) \(key) \(locale)")
                }
            }
        }
        XCTAssertEqual(copied, [], "English copied into a translated locale")
        XCTAssertGreaterThan(sentences, 500)
    }

    /// #952 PR 3: a few glossary terms in the five new languages, so a shuffled or swapped locale fails loudly.
    func testGlossaryTermsResolveInNewLanguages() {
        let expected: [(String, [AppLanguage: String])] = [
            ("settings.title", [.japanese: "設定", .korean: "설정", .german: "Einstellungen", .french: "Réglages",
                                .spanish: "Ajustes"]),
            ("common.cancel", [.japanese: "キャンセル", .korean: "취소", .german: "Abbrechen", .french: "Annuler",
                               .spanish: "Cancelar"]),
            ("common.done", [.japanese: "完了", .korean: "완료", .german: "Fertig", .french: "OK", .spanish: "OK"]),
            ("settings.language", [.japanese: "言語", .korean: "언어", .german: "Sprache", .french: "Langue",
                                   .spanish: "Idioma"]),
        ]
        for (key, values) in expected {
            for (language, value) in values {
                XCTAssertEqual(ShinL10n.lookup(key, language: language), value, "\(key) \(language.rawValue)")
            }
        }
    }

    func testFormatSpecifierParsingTreatsReorderingAsEqualAndTypesAsDistinct() {
        XCTAssertEqual(Self.specifiers("Opened %1$@ on %2$@"), Self.specifiers("已在 %2$@ 上打开 %1$@"))
        XCTAssertEqual(Self.specifiers("%1$@ · %2$lld 100%%"), ["1::@", "2:ll:int"])
        XCTAssertNotEqual(Self.specifiers("Older (%lld)"), Self.specifiers("更早 (%@)"))
    }

    /// Spec §4.2: the glossary terms the PR 2 screens lead with, in each language.
    func testGlossaryTermsResolveInEveryLanguage() {
        let expected: [(String, String, String, String)] = [
            ("home.title", "Home", "首页", "首頁"),
            ("home.section.needsYou", "Needs You", "待你处理", "待你處理"),
            ("home.section.continueWorking", "Continue Working", "继续工作", "繼續工作"),
            ("home.search.sessions", "Search sessions", "搜索会话", "搜尋工作階段"),
            ("home.newSession.title", "New session", "新建会话", "新增工作階段"),
            ("terminal.composer.placeholder", "Write a prompt…", "输入提示词…", "輸入提示詞…"),
            ("screen.title", "Remote screen", "远程屏幕", "遠端畫面"),
            ("settings.hostMonitor.title", "Host Monitor", "主机监控", "主機監控"),
            ("settings.hostMonitor.memory", "Memory", "内存", "記憶體"),
            ("settings.category.general", "General", "通用", "一般"),
            ("settings.liveActivity", "Live Activity", "实时活动", "即時動態"),
            ("onboarding.pairComputer", "Pair a Computer", "配对电脑", "配對電腦"),
        ]
        for (key, en, hans, hant) in expected {
            XCTAssertEqual(ShinL10n.lookup(key, language: .english), en, key)
            XCTAssertEqual(ShinL10n.lookup(key, language: .simplifiedChinese), hans, key)
            XCTAssertEqual(ShinL10n.lookup(key, language: .traditionalChinese), hant, key)
        }
    }
}
