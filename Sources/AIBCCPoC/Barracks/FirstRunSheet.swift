import SwiftUI

/// First launch (RFC v1.9 §8.1): the personal defaults of a barrack made on
/// this Mac — saved by `aib defaults set` into ~/.aib/defaults.json, the
/// file the CLI's first `aib init` asks about too — and what is installed
/// (`aib doctor --json`). Existing barracks keep their own settings.
/// Shown once, when aib has no saved defaults; Settings › 새 배럭 기본값
/// opens it again. With aib 1.10 it also holds the recall switch, which is
/// not a new-barrack value: it applies to every barrack on this Mac at the
/// next request (an experiment, off by default).
struct FirstRunSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var approval: Approval = .risky
    @State private var claudeMemory = "keep"
    @State private var recall = "off"
    @State private var defaults: AibDefaults?
    @State private var doctor: AibDoctor?
    @State private var loading = true
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            Text("새 배럭의 개인 기본값").font(Tokens.Font.title)
            Text("이 Mac에서 새로 만드는 배럭에만 적용됩니다 · 기존 배럭의 설정은 그대로입니다")
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            if loading {
                ProgressView().controlSize(.small)
            } else if defaults == nil {
                Text("설치된 aib가 개인 기본값을 모릅니다 — aib \(AibSetup.minimumAib) 이상으로 업데이트하세요.")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.orange)
            } else {
                Form {
                    Picker("실행 전 승인", selection: $approval) {
                        ForEach(Approval.allCases) { Text($0.label).tag($0) }
                    }
                    Text(approval.detail).font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                    Picker("Claude 자동 메모리", selection: $claudeMemory) {
                        Text("유지").tag("keep")
                        Text("새 배럭에서 끄기").tag("off")
                    }
                    Text("반복 교정: 같은 취지의 교정이 두 세션에서 나오면 규칙 후보가 됩니다(고정 — 배럭마다 기준이 다르면 팀 규칙이 갈립니다).")
                        .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                    if recallSupported {
                        Section("이 Mac의 모든 배럭 · 실험") {
                            Picker("새 요청마다 관련 기록 찾기", selection: $recall) {
                                Text("끔").tag("off")
                                Text("켬").tag("on")
                            }
                            Text("요청과 말이 겹치는 wiki·RULES·다른 세션의 결정·막힘·교정을 최대 3개(1200자) 에이전트에게 참고로 줍니다. 짧은 후속 지시와 앱이 보내는 고정 문장은 건너뜁니다. 다음 요청부터 적용 · aib recall stats")
                                .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                        }
                    }
                }
                .formStyle(.grouped)
                .frame(height: recallSupported ? 330 : 210)
            }
            if let doctor { status(doctor) }
            if let error { Text(error).font(Tokens.Font.meta).foregroundStyle(Tokens.red) }
            HStack {
                if let file = defaults?.file {
                    Text(file).font(.system(size: 10).monospaced()).foregroundStyle(Tokens.textTertiary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button("나중에") { finish() }.keyboardShortcut(.cancelAction)
                Button(saving ? "저장 중…" : "저장") { Task { await save() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(defaults == nil || saving)
            }
        }
        .padding(Tokens.Spacing.l * 1.5)
        .frame(width: 520)
        .task {
            async let read = AibSetup.defaults()
            async let checked = AibSetup.doctor()
            defaults = await read
            doctor = await checked
            if let defaults {
                approval = defaults.approval
                claudeMemory = defaults.claudeMemory
                recall = defaults.recall == "on" ? "on" : "off"
            }
            loading = false
        }
    }

    /// One line per thing the user may need to act on.
    private func status(_ doctor: AibDoctor) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("이 Mac").font(Tokens.Font.meta.weight(.semibold)).foregroundStyle(Tokens.textSecondary)
            line(doctor.clients.claude != nil, "Claude Code \(doctor.clients.claude?.version ?? "없음")",
                 doctor.hooks.claude ? "aib hook 연결됨" : "aib hook 없음 — 배럭에서 aib init 또는 aib sync")
            line(doctor.clients.codex != nil, "Codex \(doctor.clients.codex?.version ?? "없음")",
                 doctor.hooks.codex ? "aib hook 설치됨 · Codex에서 /hooks로 한 번 신뢰해야 돕니다" : "aib hook 없음 — aib hooks codex install --user")
            if let model = AgentModel.statusLine(doctor) { line(model.ok, model.title, model.detail) }
            line(!doctor.claudeAutoMemory.enabled, "Claude 자동 메모리 \(doctor.claudeAutoMemory.enabled ? "켜짐" : "꺼짐")",
                 "\(doctor.claudeAutoMemory.source) · 켜져 있으면 교정이 RULES.md 대신 이 Mac에 쌓일 수 있습니다")
            line(!doctor.codexMemories.enabled, "Codex Memories \(doctor.codexMemories.enabled ? "켜짐" : "꺼짐")",
                 doctor.codexMemories.enabled ? "Codex 홈 전체가 공유 — 배럭 A의 학습이 배럭 B로 섞입니다" : doctor.codexMemories.source)
            if let recall = doctor.recall, recall.source == "env" {
                line(true, "관련 기록 찾기 \(recall.enabled ? "켜짐" : "꺼짐")", "AIB_RECALL 환경 변수가 이 설정보다 앞섭니다")
            }
        }
        .font(Tokens.Font.meta)
    }

    private func line(_ ok: Bool, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: ok ? "checkmark.circle" : "exclamationmark.circle").foregroundStyle(ok ? Tokens.green : Tokens.orange)
            Text(title)
            Text(detail).foregroundStyle(Tokens.textTertiary).lineLimit(1).truncationMode(.middle).help(detail)
        }
    }

    private func save() async {
        saving = true
        let ok = await AibSetup.setDefault("approval", approval.rawValue)
        let memory = await AibSetup.setDefault("claude_memory", claudeMemory)
        var recalled = true
        if recallSupported { recalled = await AibSetup.setDefault("recall", recall) }
        saving = false
        if ok && memory && recalled {
            finish()
        } else {
            error = "저장하지 못했습니다 — 터미널에서 aib defaults set approval \(approval.rawValue)"
        }
    }

    /// aib 1.10 reports the switch in `doctor --json`; 1.9.0 accepts the key
    /// but has nothing behind it, so the sheet shows it only from 1.10.
    private var recallSupported: Bool { doctor?.recall != nil }

    private func finish() {
        UserDefaults.standard.set(true, forKey: AppSettings.firstRunShownKey)
        dismiss()
    }
}

extension FirstRunSheet {
    /// Once per Mac: not in self-tests, not after it was shown, and not
    /// when the CLI already saved defaults (its first `aib init` asked).
    @MainActor
    static func offerIfNeeded(_ workspace: WorkspaceModel, defaults: UserDefaults = .standard) async {
        guard !AppSettings.isSelfTest, !defaults.bool(forKey: AppSettings.firstRunShownKey) else { return }
        guard let saved = await AibSetup.defaults()?.saved, !saved else { return }
        workspace.isFirstRunPresented = true
    }
}
