import Foundation

/// CommandCenter 2.8 with aib 1.12: which model an agent runs, and whether
/// the model Codex is set to is one this account can use (`aib doctor --json`
/// → models.codex). On 2026-12-16 ~/.codex/config.toml named a model missing
/// from the account's list and every `codex exec` failed with 400.
enum AgentModel {
    /// The agent list's model line: what `aib start` passes (an invalid
    /// profile passes nothing), else what the CLI starts with.
    static func label(client: AgentClient, profile: ProviderProfile, codexConfigModel: String?) -> String? {
        guard AgentClient.agents.contains(client) else { return nil }
        let arguments = ProviderProfiles.arguments(profile, for: client)
        if arguments.contains("--model") { return ProviderProfiles.summary(profile) }
        let base = client == .codex ? codexConfigModel.map { "\($0) (config.toml)" } ?? "기본 모델" : "기본 모델"
        return arguments.contains("--effort") ? "\(base) · effort \(profile.effort)" : base
    }

    /// Codex starts on config.toml's model: no `--model` from the profile.
    static func usesCodexConfig(client: AgentClient, profile: ProviderProfile) -> Bool {
        client == .codex && !ProviderProfiles.arguments(profile, for: client).contains("--model")
    }

    /// The top-level `model` of Codex's config.toml (a profile's does not
    /// count), as aib's `_aib_codex_config_model` reads it.
    static func codexConfigModel(home: URL = CodexTranscript.home) -> String? {
        guard let text = try? String(contentsOf: home.appendingPathComponent("config.toml"), encoding: .utf8) else { return nil }
        return topLevelModel(text)
    }

    static func topLevelModel(_ toml: String) -> String? {
        for raw in toml.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { return nil }
            guard let eq = line.firstIndex(of: "="), line[..<eq].trimmingCharacters(in: .whitespaces) == "model" else { continue }
            var value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if let quote = value.first, quote == "\"" || quote == "'" {
                value.removeFirst()
                guard let end = value.firstIndex(of: quote) else { return nil }
                value = String(value[..<end])
            } else if let cut = value.firstIndex(where: { $0 == "#" || $0 == " " }) {
                value = String(value[..<cut])
            }
            return value.isEmpty ? nil : value
        }
        return nil
    }

    /// The install-status line ("기본값과 이 Mac의 상태 보기"); nil when
    /// Codex has no model set (the account default) or aib is older than 1.12.
    static func statusLine(_ doctor: AibDoctor) -> (ok: Bool, title: String, detail: String)? {
        guard let model = doctor.models?.codex, let configured = model.configured else { return nil }
        let source = model.source ?? "config.toml"
        switch model.known {
        case false?: return (false, "Codex 모델 \(configured)", "이 계정 모델 목록에 없음 — Codex가 실패합니다. \(source)의 model을 고치거나 지우세요")
        case true?: return (true, "Codex 모델 \(configured)", "계정 모델 목록에 있음 · \(source)")
        case nil: return (true, "Codex 모델 \(configured)", "확인하지 못함(Codex가 모델 목록을 주지 않음) · \(source)")
        }
    }

    /// The notice when a Codex agent starts with a model the account lacks.
    static func notice(_ doctor: AibDoctor) -> (title: String, body: String)? {
        guard let model = doctor.models?.codex, model.known == false, let configured = model.configured else { return nil }
        return ("Codex 설정 모델을 이 계정에서 쓸 수 없습니다: \(configured)",
                "\(model.source ?? "config.toml")의 model이 계정 모델 목록에 없어 Codex가 요청마다 실패할 수 있습니다. "
                + "그 줄을 고치거나 지우세요(목록: codex debug models). 앱에서는 설정의 모델 프로필로 모델을 고를 수 있습니다.")
    }

    /// Checked once per app run, at the first Codex started on its default model.
    @MainActor static var checked = false
}
