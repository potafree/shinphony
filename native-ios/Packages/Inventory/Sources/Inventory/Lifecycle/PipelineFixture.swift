import Foundation

public struct PipelineFixturePush: Sendable {
    public var eventId: String
    public var status: String
    public var category: String
    public var session: String
    public var project: String?
    public var route: AgentRouteContext?
    public var liveActivityRoute: AgentRouteContext?

    public init(
        eventId: String, status: String, category: String, session: String,
        project: String? = nil, route: AgentRouteContext? = nil,
        liveActivityRoute: AgentRouteContext? = nil
    ) {
        self.eventId = eventId
        self.status = status
        self.category = category
        self.session = session
        self.project = project
        self.route = route
        self.liveActivityRoute = liveActivityRoute
    }

    public var state: AgentState {
        switch category {
        case "question": return .question
        case "approval_required": return .approval
        case "task_started": return .working
        case "task_complete": return .done
        case "error", "task_failed", "failed": return .failed
        case "session_started": return .idle
        default:
            switch status {
            case "attention": return .question
            case "failed": return .failed
            default: return .done
            }
        }
    }

    init?(json: [String: Any]) {
        guard let eventId = json["eventId"] as? String,
              let status = json["status"] as? String,
              let details = json["details"] as? [String: Any],
              let session = details["session"] as? String else {
            return nil
        }
        self.eventId = eventId
        self.status = status
        self.category = json["category"] as? String ?? details["category"] as? String ?? ""
        self.session = session
        self.project = details["project"] as? String
        self.route = AgentRouteContext.fromRoute(details["route"] as? [String: Any])
        self.liveActivityRoute = AgentRouteContext.fromRoute(json["liveActivityRoute"] as? [String: Any])
    }
}

public struct PipelineFixtureStep: Sendable {
    public var hook: String
    public var cwd: String
    public var pushes: [PipelineFixturePush]

    public init(hook: String, cwd: String = "", pushes: [PipelineFixturePush]) {
        self.hook = hook
        self.cwd = cwd
        self.pushes = pushes
    }
}

public struct PipelineFixture: Sendable {
    public var scenario: String
    public var agent: String
    public var mux: String
    public var cwd: String
    public var steps: [PipelineFixtureStep]

    public init(scenario: String, agent: String, mux: String, cwd: String = "", steps: [PipelineFixtureStep]) {
        self.scenario = scenario
        self.agent = agent
        self.mux = mux
        self.cwd = cwd
        self.steps = steps
    }

    public init?(json: [String: Any]) {
        guard let scenario = json["scenario"] as? String,
              let agent = json["agent"] as? String,
              let mux = json["mux"] as? String,
              let rawSteps = json["steps"] as? [[String: Any]] else {
            return nil
        }
        self.scenario = scenario
        self.agent = agent
        self.mux = mux
        self.cwd = json["cwd"] as? String ?? ""
        self.steps = rawSteps.map { step in
            PipelineFixtureStep(
                hook: step["hook"] as? String ?? "",
                cwd: step["cwd"] as? String ?? "",
                pushes: ((step["pushes"] as? [[String: Any]]) ?? []).compactMap(PipelineFixturePush.init(json:))
            )
        }
    }

    public static func loadAll(directory: URL) -> [PipelineFixture] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ) else { return [] }
        return urls
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url),
                      let object = try? JSONSerialization.jsonObject(with: data),
                      let dict = object as? [String: Any] else { return nil }
                return PipelineFixture(json: dict)
            }
    }
}
