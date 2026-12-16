import SwiftUI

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

/// ⌘⇧L: topic and client → a new pane whose agent starts in learning mode.
struct LearningSheet: View {
    let workspace: WorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppConstants.Terminal.skipPermissionsKey) private var skipPermissions = false
    @State private var topic = ""
    @State private var client = AgentClient.claude

    var body: some View {
        let available = workspace.selectedBarrack.map { LearningMode.available(barrackPath: $0.path) } ?? false
        VStack(alignment: .leading, spacing: Tokens.Spacing.l) {
            Text("학습 모드 시작").font(Tokens.Font.title)
            Text("정답 대신 질문으로 스스로 답에 닿게 돕습니다. '그냥 알려줘'라고 하면 바로 답하고, '학습 모드 끝'으로 마칩니다.")
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            TextField("무엇을 배울까요? (예: Raft 합의)", text: $topic, axis: .vertical).lineLimit(2...4)
            Picker("에이전트", selection: $client) {
                ForEach(AgentClient.agents) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            if workspace.selectedBarrack != nil, !available {
                Text("aib 1.11 이상으로 aib sync 하면 쓸 수 있습니다")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            }
            HStack {
                Spacer()
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("시작") {
                    _ = workspace.launchAgent(client, skipPermissions: skipPermissions,
                                              task: LearningMode.firstRequest(topic: topic, client: client))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!LearningMode.canStart(topic: topic, barrackSelected: workspace.selectedBarrack != nil, available: available))
            }
        }
        .padding(Tokens.Spacing.l * 1.5)
        .frame(width: 460)
    }
}
