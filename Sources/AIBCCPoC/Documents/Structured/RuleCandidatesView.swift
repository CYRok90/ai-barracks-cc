import SwiftUI

/// The line at the top of the Rules list: "규칙 후보 N" when aib found a
/// correction given in two sessions (RFC v1.9 §8.5). Nothing at all when
/// there is none, or the installed aib has no `rules candidates`.
struct RuleCandidatesBanner: View {
    let barrack: Barrack
    /// Bumped on any file event in the barrack; the list is re-read a
    /// moment after the events stop (an agent writing a session file).
    var changes = 0
    var openSession: (String) -> Void = { _ in }
    var openRules: () -> Void = {}
    @State private var found: RuleCandidates?
    @State private var presented = false

    var body: some View {
        Group {
            if let found, !found.candidates.isEmpty {
                Button { presented = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Tokens.orange)
                        Text("규칙 후보 \(found.candidates.count)").font(Tokens.Font.bodyMedium)
                        Spacer()
                        Text("검토").font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
                    }
                    .padding(.horizontal, Tokens.Spacing.m).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(Tokens.orange.opacity(0.10))
                .help("같은 취지의 교정이 두 세션에서 나왔습니다 — 규칙으로 채택하거나 기각합니다")
            }
        }
        .task(id: "\(barrack.id)#\(changes)") {
            // Many events in a row (an agent writing): read once they settle.
            if changes > 0 { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }
            let next = await RuleCandidatesClient.list(in: barrack.path)
            guard !Task.isCancelled else { return }
            found = next
        }
        .sheet(isPresented: $presented) {
            if let found {
                RuleCandidatesView(barrack: barrack, initial: found, openSession: { id in presented = false; openSession(id) },
                                   openRules: { presented = false; openRules() }, onChange: { self.found = $0 })
            }
        }
    }
}

/// Reviewing rule candidates (RFC v1.9 §8.5–8.6): the evidence as each
/// session's condition / action gist (never a prompt), the proposed text
/// to edit, a similar existing rule, aib's size checks, and what the next
/// session will read once it is adopted. Adopting writes RULES.md Learned
/// only; moving a rule to Must Always/Never stays the user's edit.
struct RuleCandidatesView: View {
    let barrack: Barrack
    let openSession: (String) -> Void
    let openRules: () -> Void
    let onChange: (RuleCandidates?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var candidates: RuleCandidates
    @State private var selection: RuleCandidates.Candidate.ID?
    @State private var text = ""
    @State private var check: RulesCheck?
    @State private var working = false
    @State private var message: (text: String, ok: Bool)?

    init(barrack: Barrack, initial: RuleCandidates, openSession: @escaping (String) -> Void, openRules: @escaping () -> Void,
         onChange: @escaping (RuleCandidates?) -> Void) {
        self.barrack = barrack
        self.openSession = openSession
        self.openRules = openRules
        self.onChange = onChange
        _candidates = State(initialValue: initial)
        _selection = State(initialValue: initial.candidates.first?.id)
        _text = State(initialValue: initial.candidates.first?.rule ?? "")
    }

    private var selected: RuleCandidates.Candidate? { candidates.candidates.first { $0.id == selection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(Tokens.Spacing.l)
            Divider()
            HStack(spacing: 0) {
                List(candidates.candidates, selection: $selection) { candidate in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(candidate.rule).font(Tokens.Font.body).lineLimit(2)
                        Text("\(candidate.kind.label) · 세션 \(candidate.sessions)개")
                            .font(Tokens.Font.meta).foregroundStyle(candidate.kind == .repeat ? Tokens.textSecondary : Tokens.orange)
                    }
                    .tag(candidate.id)
                }
                .listStyle(.sidebar)
                .frame(width: 240)
                Divider()
                if let selected {
                    ScrollView { detail(selected).padding(Tokens.Spacing.l) }
                } else {
                    ContentUnavailableView("검토할 후보가 없습니다", systemImage: "checkmark.circle")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            footer.padding(Tokens.Spacing.m)
        }
        .frame(width: 820, height: 600)
        .onChange(of: selection) { text = selected?.rule ?? ""; check = nil; message = nil }
        .task(id: text) {
            // aib rules check on the edited text, once typing pauses.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, !RuleCandidatesClient.singleLine(text).isEmpty else { return }
            let next = await RuleCandidatesClient.check(RuleCandidatesClient.singleLine(text), in: barrack.path)
            if !Task.isCancelled { check = next }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("규칙 후보 \(candidates.candidates.count)").font(Tokens.Font.title)
            Text("세션 \(candidates.scanned.withCorrections)개의 교정 \(candidates.scanned.corrections)건 중 미결 \(candidates.scanned.open)건 · 같은 취지의 독립된 교정 2회부터 후보가 됩니다")
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
        }
    }

    @ViewBuilder
    private func detail(_ candidate: RuleCandidates.Candidate) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            switch candidate.kind {
            case .conflict:
                Label("반대 방향의 교정입니다 — 생각이 바뀐 것인지, 어떤 조건의 예외인지 확인하세요", systemImage: "arrow.left.arrow.right")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.orange)
            case .ineffective:
                Label("비슷한 규칙이 이미 있는데도 같은 교정이 다시 나왔습니다 — 새 규칙 대신 그 규칙을 고쳐 쓰거나 Must로 올릴지 보세요",
                      systemImage: "exclamationmark.triangle")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.orange)
            case .repeat:
                EmptyView()
            }
            section("근거 · 각 세션의 Corrections 요지") {
                ForEach(candidate.sources) { source in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(source.date).font(Tokens.Font.numeric)
                            Text(source.client).font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
                            Button("\(source.sid):\(source.line)") { openSession(source.sid) }
                                .buttonStyle(.link).font(.system(size: 11).monospaced())
                                .help("History에서 이 세션 기록 열기")
                        }
                        Text(source.text).font(Tokens.Font.body).textSelection(.enabled)
                    }
                }
            }
            if !candidate.similarRules.isEmpty {
                section("비슷한 기존 규칙") {
                    ForEach(candidate.similarRules) { rule in similarRow(rule) }
                }
            }
            section("제안 문구") {
                TextField("", text: $text, axis: .vertical).lineLimit(2...5).textFieldStyle(.roundedBorder)
                Text("적용 범위: 이 배럭 · 팀 공유 (RULES.md Learned)").font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                ForEach(RuleCandidatesClient.warnings(text: text, sources: candidate.sources, budget: candidates.rulesBudget,
                                                      noCondition: check?.noCondition ?? (text == candidate.rule ? candidate.noCondition : nil)),
                        id: \.self) {
                    Label($0, systemImage: "exclamationmark.triangle").font(Tokens.Font.meta).foregroundStyle(Tokens.orange)
                }
                if let check, !check.similar.isEmpty, check.similar != candidate.similarRules {
                    Text("이 문구와 비슷한 기존 규칙(aib rules check) — 적용 조건과 뜻이 같으면 새 규칙 대신 합치세요")
                        .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
                    ForEach(check.similar) { rule in similarRow(rule) }
                }
            }
            section("채택 후 다음 세션 — RULES.md · Learned (매 세션 읽음)") {
                Text(RuleCandidatesClient.learnedLine(text, sources: candidate.sources))
                    .font(.system(size: 11).monospaced()).textSelection(.enabled)
                Text("Claude·Codex 모두 세션을 시작할 때 RULES.md를 읽습니다. Must Always/Never로 옮기는 것은 Rules 편집에서 직접 정합니다.")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
            }
        }
    }

    private var footer: some View {
        HStack {
            if let message {
                Text(message.text).font(Tokens.Font.meta).foregroundStyle(message.ok ? Tokens.green : Tokens.red).lineLimit(2)
            }
            Spacer()
            Button("닫기") { dismiss() }.keyboardShortcut(.cancelAction)
            if let selected {
                Button("기각") { Task { await dismissCandidate(selected, .reject) } }
                    .help("이 후보와 비슷한 후보를 이 Mac에서 다시 올리지 않습니다")
                Button("이번만 넘기기") { Task { await dismissCandidate(selected, .once) } }
                    .help("지금까지의 교정은 세지 않습니다. 새 교정이 다시 쌓이면 다시 올라옵니다")
                Button("규칙 채택") { Task { await adopt(selected) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(RuleCandidatesClient.singleLine(text).isEmpty)
            }
        }
        .disabled(working)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Tokens.Font.meta.weight(.semibold)).foregroundStyle(Tokens.textSecondary)
            content()
        }
    }

    private func similarRow(_ rule: RuleCandidates.SimilarRule) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button("RULES.md:\(rule.line)", action: openRules).buttonStyle(.link).font(.system(size: 11).monospaced())
                .help("Rules에서 RULES.md 열기")
            Text(String(format: "%.2f", rule.similarity)).font(Tokens.Font.numeric).foregroundStyle(Tokens.textTertiary)
            Text(rule.text).font(Tokens.Font.meta).lineLimit(2)
        }
    }

    // MARK: - Actions

    private func adopt(_ candidate: RuleCandidates.Candidate) async {
        working = true
        defer { working = false }
        switch await RuleCandidatesClient.adopt(id: candidate.id, text: RuleCandidatesClient.singleLine(text), in: barrack.path) {
        case let .success(adopted):
            message = ("RULES.md Learned에 추가: \(adopted.line)", true)
            await reload()
        case let .failure(failure):
            message = (failure.message, false)
        }
    }

    private func dismissCandidate(_ candidate: RuleCandidates.Candidate, _ how: RuleCandidatesClient.Dismissal) async {
        working = true
        defer { working = false }
        switch await RuleCandidatesClient.dismiss(id: candidate.id, how, in: barrack.path) {
        case .success:
            message = (how == .reject ? "기각했습니다 — 비슷한 후보는 이 Mac에서 다시 올라오지 않습니다" : "이번 교정은 넘겼습니다", true)
            await reload()
        case let .failure(failure):
            message = (failure.message, false)
        }
    }

    private func reload() async {
        let next = await RuleCandidatesClient.list(in: barrack.path)
        onChange(next)
        guard let next else { return }
        candidates = next
        if !next.candidates.contains(where: { $0.id == selection }) { selection = next.candidates.first?.id }
    }
}
