import SwiftUI

/// v1 System's batch sync (Codex parity audit P05): every barrack with its
/// aib version, any subset picked by hand or "업데이트 필요만", a dry run or
/// the real sync, and a result per barrack. The selection is fixed when a
/// run starts; one barrack failing does not stop the others.
///
/// aib 1.9.0: a dry run is aib's structured preview (`--dry-run --json`):
/// what each barrack would create or change, and whether its GROWTH.md still
/// has the old correction policy. Switching that policy is the user's choice
/// per barrack (`--growth-policy`); sync never does it by itself (RFC v1.9 §8.4).
@MainActor
@Observable
final class BarrackSyncModel {
    typealias Runner = @Sendable (_ path: String, _ dryRun: Bool, _ growthPolicy: Bool) async -> Result

    struct Row: Identifiable, Equatable {
        let barrack: Barrack
        /// agent.yaml's aib_version ("" when absent).
        let version: String
        var id: Barrack.ID { barrack.id }
    }

    struct Result: Equatable, Sendable {
        let success: Bool
        let output: String
        /// A dry run's preview (aib 1.9.0+); nil for a real run or an older aib.
        var preview: AibPreview? = nil
    }

    let rows: [Row]
    let cliVersion: String
    var selected: Set<Barrack.ID> = []
    var dryRun = true
    /// Barracks whose GROWTH.md correction rows the user chose to switch.
    var growthUpdates: Set<Barrack.ID> = []
    private(set) var results: [Barrack.ID: Result] = [:]
    private(set) var running = false
    /// Whether the last run was a dry run (what the results mean).
    private(set) var lastRunWasDry = true
    @ObservationIgnored private let runner: Runner

    init(barracks: [Barrack], cliVersion: String, runner: @escaping Runner = BarrackSyncModel.aibSync) {
        rows = barracks.map { Row(barrack: $0, version: Self.version(of: $0)) }
        self.cliVersion = cliVersion
        self.runner = runner
    }

    func isOutdated(_ row: Row) -> Bool {
        !cliVersion.isEmpty && !row.version.isEmpty && row.version != cliVersion
    }

    func selectAll() { selected = Set(rows.map(\.id)) }
    func selectNone() { selected = [] }
    func selectOutdated() { selected = Set(rows.filter(isOutdated).map(\.id)) }

    /// One barrack at a time (a real sync re-registers it), in list order.
    func run() async {
        guard !running else { return }
        let targets = rows.filter { selected.contains($0.id) }
        let dry = dryRun
        guard !targets.isEmpty else { return }
        running = true
        lastRunWasDry = dry
        results = [:]
        for row in targets {
            results[row.id] = await runner(row.barrack.path, dry, growthUpdates.contains(row.id))
        }
        running = false
    }

    nonisolated static func version(of barrack: Barrack) -> String {
        guard let yaml = try? String(contentsOfFile: barrack.path + "/agent.yaml", encoding: .utf8),
              let line = yaml.split(separator: "\n").first(where: { $0.hasPrefix("aib_version:") }) else { return "" }
        return line.dropFirst("aib_version:".count).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
    }

    /// `aib sync [--dry-run [--json]] [--growth-policy] .` in the barrack;
    /// real syncs go through the write queue shared with every other aib
    /// write. A dry run asks for aib's preview first and falls back to the
    /// text dry run when the installed aib has none (older than 1.9.0).
    static let aibSync: Runner = { path, dryRun, growthPolicy in
        let run = { @Sendable (command: String) in
            await ProcessOutput.runWithStatus(URL(fileURLWithPath: "/bin/zsh"), UserShell.loginArguments(command), in: path)
        }
        if dryRun {
            let json = await run(AibSetup.syncCommand(dryRun: true, growthPolicy: growthPolicy))
            if json.status == 0, let preview = AibJSON.parse(json.output, as: AibPreview.self) {
                return Result(success: true, output: BarrackSyncModel.describe(preview), preview: preview)
            }
            let text = await run("aib sync --dry-run .")
            return Result(success: text.status == 0, output: text.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let command = AibSetup.syncCommand(dryRun: false, growthPolicy: growthPolicy)
        let result = await AibWriteQueue.run { await run(command) }
        return Result(success: result.status == 0, output: result.output.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The preview as text (the row's output box, for copying).
    nonisolated static func describe(_ preview: AibPreview) -> String {
        (["생성 \(preview.summary.create) · 갱신 \(preview.summary.update) · 유지 \(preview.summary.keep)"]
            + preview.changes.map { "\($0.action == .create ? "create" : "update")  \($0.path)" }).joined(separator: "\n")
    }
}

struct BarrackSyncSheet: View {
    let workspace: WorkspaceModel
    @State var model: BarrackSyncModel
    @Environment(\.dismiss) private var dismiss
    @State private var expanded: Barrack.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            HStack {
                Text("배럭 Sync").font(Tokens.Font.title)
                Spacer()
                Text(model.cliVersion.isEmpty ? "aib CLI 버전 확인 중" : "aib CLI v\(model.cliVersion)")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            }
            HStack {
                Button("전체") { model.selectAll() }
                Button("없음") { model.selectNone() }
                Button("업데이트 필요만") { model.selectOutdated() }
                Spacer()
                Toggle("미리보기(dry-run)", isOn: $model.dryRun).toggleStyle(.checkbox)
            }
            .controlSize(.small)
            .disabled(model.running)
            List(model.rows) { row in rowView(row) }
                .frame(minHeight: 220)
            HStack {
                if model.running { ProgressView().controlSize(.small) }
                Text(summary).font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
                Spacer()
                Button("닫기") { dismiss() }.keyboardShortcut(.cancelAction).disabled(model.running)
                Button(model.dryRun ? "미리보기 \(model.selected.count)" : "Sync \(model.selected.count)") {
                    Task {
                        await model.run()
                        if !model.lastRunWasDry { workspace.refreshBarracks() }
                    }
                }
                .disabled(model.selected.isEmpty || model.running)
            }
        }
        .padding(Tokens.Spacing.l * 1.5)
        .frame(width: 620, height: 520)
    }

    private func rowView(_ row: BarrackSyncModel.Row) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle(isOn: Binding(get: { model.selected.contains(row.id) },
                                     set: { model.selected = $0 ? model.selected.union([row.id]) : model.selected.subtracting([row.id]) })) {
                    Text(row.barrack.name).font(Tokens.Font.body)
                }
                .toggleStyle(.checkbox)
                .disabled(model.running)
                Spacer()
                Text(row.version.isEmpty ? "버전 없음" : "v\(row.version)").font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
                Text(model.isOutdated(row) ? "업데이트 필요" : "최신")
                    .font(Tokens.Font.meta).foregroundStyle(model.isOutdated(row) ? Tokens.orange : Tokens.green)
                if let result = model.results[row.id] {
                    Button {
                        expanded = expanded == row.id ? nil : row.id
                    } label: {
                        Image(systemName: result.success ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(result.success ? Tokens.green : Tokens.red)
                    }
                    .buttonStyle(.borderless)
                    .help(result.success ? "성공 — 눌러서 출력 보기" : "실패 — 눌러서 출력 보기")
                }
            }
            if let preview = model.results[row.id]?.preview, preview.growthPolicy.updateAvailable {
                Toggle("교정 정책 업데이트(GROWTH.md, 선택)", isOn: Binding(
                    get: { model.growthUpdates.contains(row.id) },
                    set: { model.growthUpdates = $0 ? model.growthUpdates.union([row.id]) : model.growthUpdates.subtracting([row.id]) }))
                    .toggleStyle(.checkbox).font(Tokens.Font.meta).disabled(model.running)
                    .help("GROWTH.md는 사용자 파일이라 sync가 바꾸지 않습니다. 고르면 다음 미리보기·Sync에서 교정 두 줄만 1.9.0 문구로 바꿉니다.")
            }
            if expanded == row.id, let result = model.results[row.id] {
                if let preview = result.preview {
                    AibPreviewView(preview: preview, showsAgentView: false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView {
                        Text(result.output.isEmpty ? "(출력 없음)" : result.output)
                            .font(.system(size: 11).monospaced()).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 140)
                }
            }
        }
    }

    private var summary: String {
        guard !model.results.isEmpty else { return "\(model.selected.count)개 선택" }
        let failed = model.results.values.filter { !$0.success }.count
        let kind = model.lastRunWasDry ? "미리보기" : "Sync"
        return "\(kind): 성공 \(model.results.count - failed) · 실패 \(failed)"
    }
}
