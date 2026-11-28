import Foundation
@testable import SwitchStationCore

enum Fixture {
    static let t0 = Date(timeIntervalSince1970: 1_791_162_000)

    static func event(_ type: AgentEventType, _ sid: String = "s1", provider: AgentProvider = .claude,
                      cwd: String? = "/Users/me/code/proj", projectDir: String? = nil, bg: Int? = nil,
                      ms: Int64? = nil, key: String? = nil) -> AgentEvent {
        AgentEvent(provider: provider, eventType: type, sessionId: sid, cwd: cwd, projectDir: projectDir,
                   backgroundTasks: bg, timestamp: t0, timestampMs: ms, inputKey: key)
    }

    static func binding(_ title: String, app: String = "Cursor", at: Date = t0) -> WindowBinding {
        WindowBinding(bundleIdentifier: "com.todesktop.cursor", applicationName: app, pid: 635,
                      capturedTitle: title, capturedFrame: nil, windowRef: nil, capturedAt: at)
    }

    /// Label deriver with no filesystem access (no git roots).
    static let noGit = LabelDeriver(exists: { _ in false })

    static func id(_ sid: String = "s1", _ provider: AgentProvider = .claude) -> String {
        AgentSession.makeID(provider: provider, sourceSessionId: sid)
    }
}

/// Mutable clock for store tests.
final class TestClock: @unchecked Sendable {
    var now = Fixture.t0
    func advance(_ s: TimeInterval) { now = now.addingTimeInterval(s) }
}
