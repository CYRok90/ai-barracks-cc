import Foundation

/// Learning mode (aib 1.11 default skill `learning-mode`): a new agent pane whose
/// first request is the client's explicit skill call, so it starts as a tutor.
enum LearningMode {
    static let skillPath = "skills/learning-mode/SKILL.md"

    /// `/learning-mode <topic>` (Claude) or `$learning-mode <topic>` (Codex) —
    /// both start learning mode as a first request (RFC v1.11 §6.1). The topic
    /// is trimmed and its lines joined with one space.
    static func firstRequest(topic: String, client: AgentClient) -> String {
        let oneLine = topic.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return (client == .codex ? "$learning-mode " : "/learning-mode ") + oneLine
    }

    /// The barrack has the skill (aib 1.11 and later put it there).
    static func available(barrackPath: String) -> Bool {
        FileManager.default.fileExists(atPath: URL(fileURLWithPath: barrackPath).appendingPathComponent(skillPath).path)
    }

    static func canStart(topic: String, barrackSelected: Bool, available: Bool) -> Bool {
        barrackSelected && available && !topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
