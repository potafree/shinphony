import Foundation

public struct PaneExpect: Sendable, Hashable {
    public var multiplexer: String
    public var window: String
    public init(multiplexer: String, window: String) {
        self.multiplexer = multiplexer
        self.window = window
    }
}

public struct PushExpect: Sendable, Hashable {
    public var category: String?
    public var route: PaneExpect?
    public var hasRoute: Bool
    public init(category: String?, route: PaneExpect?, hasRoute: Bool) {
        self.category = category
        self.route = route
        self.hasRoute = hasRoute
    }
}

public struct BundleExpect: Sendable, Hashable {
    public var fixed: String?
    public var relay: String?
    public var pushes: [PushExpect]?
    public var tapsPanes: [PaneExpect?]
    public var rows: [(session: String, state: String)]
    public var shown: [(tap: Int, shown: String)]
    public var appTrace: String?

    public init(fixed: String? = nil, relay: String? = nil, pushes: [PushExpect]? = nil, tapsPanes: [PaneExpect?] = [], rows: [(session: String, state: String)] = [], shown: [(tap: Int, shown: String)] = [], appTrace: String? = nil) {
        self.fixed = fixed
        self.relay = relay
        self.pushes = pushes
        self.tapsPanes = tapsPanes
        self.rows = rows
        self.shown = shown
        self.appTrace = appTrace
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(fixed)
        hasher.combine(relay)
        hasher.combine(pushes)
        hasher.combine(appTrace)
    }

    public static func == (lhs: BundleExpect, rhs: BundleExpect) -> Bool {
        lhs.fixed == rhs.fixed && lhs.relay == rhs.relay && lhs.pushes == rhs.pushes
            && lhs.appTrace == rhs.appTrace && lhs.tapsPanes.count == rhs.tapsPanes.count
            && zip(lhs.rows, rhs.rows).allSatisfy { $0.session == $1.session && $0.state == $1.state }
            && zip(lhs.shown, rhs.shown).allSatisfy { $0.tap == $1.tap && $0.shown == $1.shown }
    }

    init?(json: [String: JSONValue]) {
        fixed = json["fixed"]?.stringValue
        relay = json["relay"]?.stringValue
        appTrace = json["appTrace"]?.stringValue
        tapsPanes = []
        rows = []
        shown = []
        pushes = nil
        if let pushesJSON = json["pushes"]?.arrayValue {
            pushes = pushesJSON.map { push in
                var route: PaneExpect?
                var hasRoute = false
                if let routeJSON = push["route"], routeJSON.objectValue != nil {
                    hasRoute = true
                    route = PaneExpect(
                        multiplexer: routeJSON["multiplexer"]?.stringValue ?? "",
                        window: routeJSON["window"]?.stringValue ?? "")
                }
                return PushExpect(category: push["category"]?.stringValue, route: route, hasRoute: hasRoute)
            }
        }
        if let tapsJSON = json["taps"]?.arrayValue {
            tapsPanes = tapsJSON.map { tap in
                guard let pane = tap["pane"]?.objectValue else { return nil }
                return PaneExpect(multiplexer: pane["multiplexer"]?.stringValue ?? "", window: pane["window"]?.stringValue ?? "")
            }
        }
        if let rowsJSON = json["rows"]?.arrayValue {
            rows = rowsJSON.compactMap { row in
                guard let session = row["session"]?.stringValue, let state = row["state"]?.stringValue else { return nil }
                return (session, state)
            }
        }
        if let shownJSON = json["shown"]?.arrayValue {
            shown = shownJSON.compactMap { entry in
                guard let tap = entry["tap"]?.intValue, let shown = entry["shown"]?.stringValue else { return nil }
                return (tap, shown)
            }
        }
    }
}

public struct TraceBundle: Sendable {
    public var version: Int
    public var name: String?
    public var note: String?
    public var created: Date?
    public var windowFrom: Date?
    public var windowTo: Date?
    public var pairing: String?
    public var hook: [JSONValue]
    public var app: [TapTraceRecord]
    public var expect: BundleExpect?
    public var seed: Int?

    public init(version: Int, name: String? = nil, note: String? = nil, created: Date? = nil, windowFrom: Date? = nil, windowTo: Date? = nil, pairing: String? = nil, hook: [JSONValue] = [], app: [TapTraceRecord] = [], expect: BundleExpect? = nil, seed: Int? = nil) {
        self.version = version
        self.name = name
        self.note = note
        self.created = created
        self.windowFrom = windowFrom
        self.windowTo = windowTo
        self.pairing = pairing
        self.hook = hook
        self.app = app
        self.expect = expect
        self.seed = seed
    }

    public var isGenerated: Bool { seed != nil }

    public static func parse(_ data: Data) throws -> TraceBundle {
        let root = try JSONValue.parse(data)
        guard let object = root.objectValue, let version = object["v"]?.intValue else {
            throw TraceBundleError.malformed("missing v")
        }
        if version != 1 { throw TraceBundleError.malformed("v=\(version)") }
        var app: [TapTraceRecord] = []
        for entry in object["app"]?.arrayValue ?? [] {
            guard let recordObject = entry.objectValue, let record = TapTraceRecord(json: recordObject) else {
                throw TraceBundleError.malformed("unreadable app record: \(entry)")
            }
            app.append(record)
        }
        let expect = object["expect"]?.objectValue.flatMap(BundleExpect.init(json:))
        return TraceBundle(
            version: version,
            name: object["name"]?.stringValue,
            note: object["note"]?.stringValue,
            created: object["created"]?.stringValue.flatMap(parseTraceDate),
            windowFrom: object["window"]?["from"]?.stringValue.flatMap(parseTraceDate),
            windowTo: object["window"]?["to"]?.stringValue.flatMap(parseTraceDate),
            pairing: object["pairing"]?.stringValue,
            hook: object["hook"]?.arrayValue ?? [],
            app: app,
            expect: expect,
            seed: object["seed"]?.intValue)
    }

    public func jsonObject() -> [String: JSONValue] {
        var object: [String: JSONValue] = [
            "v": .int(version),
            "created": .string(formatTraceDate(created ?? Date())),
            "window": .object([
                "from": .string(formatTraceDate(windowFrom ?? Date())),
                "to": .string(formatTraceDate(windowTo ?? Date())),
            ]),
            "hook": .array(hook),
            "app": .array(app.map { .object($0.jsonObject()) }),
        ]
        if let name { object["name"] = .string(name) }
        if let note { object["note"] = .string(note) }
        if let pairing { object["pairing"] = .string(pairing) }
        return object
    }

    public var isReplayable: Bool {
        if !app.isEmpty { return true }
        return !isGenerated && expect?.pushes != nil
    }

    public func replayFailures() -> [String] {
        var failures: [String] = []
        if let windowFrom, let windowTo, windowFrom > windowTo {
            failures.append("window from after to")
        }
        for record in app where record.outcome != .ok && record.reason == nil {
            failures.append("non-ok \(record.step.rawValue) record without a reason")
        }
        if !isGenerated, let pushes = expect?.pushes {
            let delivered = hook.compactMap { entry -> (category: String?, route: PaneExpect?, hasRoute: Bool)? in
                guard entry["step"]?.stringValue == "deliver",
                      let push = entry["data"]?["push"],
                      entry["outcome"]?.stringValue == "ok" || entry["data"]?["code"]?.stringValue == "accepted"
                else { return nil }
                let routeJSON = push["details"]?["route"] ?? push["liveActivityRoute"]
                var route: PaneExpect?
                var hasRoute = false
                if let routeObject = routeJSON?.objectValue {
                    hasRoute = true
                    route = PaneExpect(multiplexer: routeObject["multiplexer"]?.stringValue ?? "", window: routeObject["window"]?.stringValue ?? "")
                }
                return (push["category"]?.stringValue, route, hasRoute)
            }
            if delivered.count != pushes.count {
                failures.append("expect.pushes \(pushes.count) != delivered pushes \(delivered.count)")
            } else {
                for (want, got) in zip(pushes, delivered) {
                    if let category = want.category, category != got.category {
                        failures.append("push category \(want.category!) != \(got.category ?? "nil")")
                    }
                    if want.hasRoute {
                        if want.route?.multiplexer != got.route?.multiplexer || want.route?.window != got.route?.window {
                            failures.append("push route \(String(describing: want.route)) != \(String(describing: got.route))")
                        }
                    } else if got.hasRoute {
                        failures.append("push expected no route, delivered \(String(describing: got.route))")
                    }
                }
            }
        }
        if !app.isEmpty, let expect {
            let shownRecords = app.compactMap { record -> String? in
                guard record.step == .shown, let reason = record.reason else { return nil }
                return reason.code
            }
            let wantShown = expect.shown.map { $0.shown }
            if !wantShown.isEmpty {
                let got = shownRecords.filter { code in wantShown.contains(code) }
                if got != wantShown {
                    failures.append("expect.shown \(wantShown) != app shown \(shownRecords)")
                }
            }
            let openedPanes: [PaneExpect] = app.compactMap { record in
                guard record.step == .execute, record.reason == .executeOpened || record.reason == .executeFront,
                      let tab = record.data?["tab"]?.objectValue,
                      let mux = tab["mux"]?.stringValue, let name = tab["name"]?.stringValue
                else { return nil }
                return PaneExpect(multiplexer: mux, window: name)
            }
            let wantPanes = expect.tapsPanes.compactMap { $0 }
            if !wantPanes.isEmpty {
                for pane in wantPanes where !openedPanes.contains(pane) {
                    failures.append("expect tap pane \(pane.multiplexer):\(pane.window) not opened in app records")
                }
            }
            for row in expect.rows {
                let states = app.compactMap { record -> String? in
                    guard record.step == .row, record.session == row.session, record.reason != .rowRead,
                          record.reason != .rowReadOlder, record.reason != .rowSnapshot,
                          record.reason != .rowEntryRead, record.reason != .rowGone
                    else { return nil }
                    return record.data?["state"]?.stringValue
                }
                if let last = states.last, last != row.state {
                    failures.append("expect row \(row.session) state \(row.state) != last app row state \(last)")
                }
            }
        }
        return failures
    }
}

public enum TraceBundleError: Error {
    case malformed(String)
}
