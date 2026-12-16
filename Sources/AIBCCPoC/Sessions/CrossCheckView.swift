import SwiftUI

/// The session detail's cross-check line (aib 1.12 `aib verify`): the last
/// answer, and a button that asks the other client again. Pressed for
/// (orange) when the session ended with Check failed, not run, or missing.
struct CrossCheckControl: View {
    let barrack: String
    let sessionID: String
    let check: DoneCheck
    let ended: Bool
    /// The run finished: History re-reads the answers for its rows.
    var onChange: () -> Void = {}
    @State private var answer: CrossCheck?
    @State private var running = false
    @State private var failure: String?

    var body: some View {
        if CrossCheckClient.available(check) {
            HStack(spacing: Tokens.Spacing.s) {
                if let answer {
                    CrossCheckChip(answer: answer)
                    Text(answer.summary).font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
                        .lineLimit(1).truncationMode(.tail).help(answer.help)
                }
                if running {
                    ProgressView().controlSize(.small)
                    Text("다른 클라이언트가 기록을 읽는 중…").font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                } else {
                    Button(answer == nil ? "교차 확인" : "다시 확인") { Task { await run() } }
                        .controlSize(.small)
                        .tint(answer == nil && CrossCheckClient.suggested(check, ended: ended) ? Tokens.orange : nil)
                        .help("세션을 연 쪽이 아닌 클라이언트(Claude ↔ Codex)가 도구 없이 이 기록만 읽고, 기록이 Done을 뒷받침하는지 판정합니다. 몇십 초와 토큰이 듭니다.")
                }
                if let failure {
                    Text(failure).font(Tokens.Font.meta).foregroundStyle(Tokens.red).lineLimit(1).help(failure)
                }
            }
            .task(id: sessionID) { answer = CrossCheck.read(barrackPath: barrack, sessionID: sessionID) }
        }
    }

    private func run() async {
        running = true
        failure = nil
        let result = await CrossCheckClient.run(sessionID: sessionID, in: barrack)
        running = false
        switch result {
        case let .success(value): answer = value; onChange()
        case let .failure(error): failure = error.message
        }
    }
}

/// One chip in the Done·Check row's style, colored by the verdict.
struct CrossCheckChip: View {
    let answer: CrossCheck

    var body: some View {
        Text(answer.label)
            .font(Tokens.Font.meta)
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(color.opacity(0.5)))
            .lineLimit(1)
            .fixedSize()
            .help(answer.help)
    }

    private var color: Color {
        switch answer.verdict {
        case .met: Tokens.green
        case .notMet: Tokens.red
        case .unclear: Tokens.orange
        }
    }
}
