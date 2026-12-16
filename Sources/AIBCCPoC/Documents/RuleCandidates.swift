import Foundation

/// `aib rules candidates --json` (aib 1.9.0): a correction the user gave in
/// two sessions (each session's `## Corrections`, a gist, never the prompt)
/// becomes a rule candidate. The user adopts it into RULES.md Learned or
/// dismisses it; aib does the pairing, the writing and the bookkeeping
/// (RFC v1.9 §4, §8.5).
struct RuleCandidates: Decodable, Equatable, Sendable {
    struct Scanned: Decodable, Equatable, Sendable {
        let sessions, withCorrections, corrections, open: Int
        enum CodingKeys: String, CodingKey { case sessions, corrections, open, withCorrections = "with_corrections" }
    }
    struct Source: Decodable, Equatable, Sendable, Identifiable {
        let sid, path: String
        let line: Int
        let date, client, text, key: String
        var id: String { key }
    }
    struct SimilarRule: Decodable, Equatable, Sendable, Identifiable {
        let line: Int
        let similarity: Double
        let text: String
        var id: Int { line }
    }
    struct Candidate: Decodable, Equatable, Sendable, Identifiable {
        enum Kind: String, Decodable, Sendable {
            /// Two sessions, same direction.
            case `repeat`
            /// A rule like it is already in RULES.md and the correction came again.
            case ineffective
            /// Opposite directions: a change of mind, or an exception.
            case conflict

            var label: String {
                switch self {
                case .repeat: "반복"
                case .ineffective: "규칙이 있는데도 반복"
                case .conflict: "반대 방향 — 변경 또는 예외"
                }
            }
        }
        let id: String
        let kind: Kind
        let rule: String
        let condition: String
        let action: String
        let similarity: Double
        let sessions: Int
        let sources: [Source]
        let similarRules: [SimilarRule]
        let conflictsWith: [String]
        let bytes: Int
        let overLimit: Bool
        /// aib 1.12: the rule never says when it applies (nil before 1.12).
        let noCondition: Bool?
        enum CodingKeys: String, CodingKey {
            case id, kind, rule, condition, action, similarity, sessions, sources, bytes
            case similarRules = "similar_rules", conflictsWith = "conflicts_with", overLimit = "over_limit"
            case noCondition = "no_condition"
        }
    }
    struct Budget: Decodable, Equatable, Sendable { let bytes, max: Int; let over: Bool }

    let scanned: Scanned
    let candidates: [Candidate]
    let rulesBudget: Budget
    enum CodingKeys: String, CodingKey { case scanned, candidates, rulesBudget = "rules_budget" }
}

/// `aib rules check "<text>" --json`: existing RULES bullets like a new one.
struct RulesCheck: Decodable, Equatable, Sendable {
    struct Budget: Decodable, Equatable, Sendable { let bytes, max, after: Int; let over: Bool }
    let bytes: Int
    let overLimit: Bool
    let budget: Budget
    let similar: [RuleCandidates.SimilarRule]
    /// aib 1.12: the text never says when it applies (nil before 1.12).
    let noCondition: Bool?
    enum CodingKeys: String, CodingKey { case bytes, budget, similar, overLimit = "over_limit", noCondition = "no_condition" }
}

/// `aib rules adopt <id> --text … --json`: the line written to Learned.
struct RuleAdopted: Decodable, Equatable, Sendable {
    let id: String
    let line: String
    let rulesBytes: Int
    enum CodingKeys: String, CodingKey { case id, line, rulesBytes = "rules_bytes" }
}

enum RuleCandidatesClient {
    typealias Runner = @Sendable (_ command: String, _ directory: String) async -> (output: String, status: Int32)

    /// aib's limits, for the warnings shown before adopting (aib checks again).
    static let bulletLimit = 600
    /// aib 1.12: a rule with no "when" is the kind two rules end up disputing.
    static let conditionWarning = "적용 조건이 안 보입니다 — '…할 때'·'…에서'처럼 언제 따르는지 붙이세요"

    static let liveRunner: Runner = { command, directory in
        await ProcessOutput.runWithStatus(URL(fileURLWithPath: "/bin/zsh"), UserShell.loginArguments(command), in: directory)
    }

    static let listCommand = AibSetup.command(["rules", "candidates", "--json"])

    static func checkCommand(_ text: String) -> String { AibSetup.command(["rules", "check", text, "--json"]) }

    static func adoptCommand(id: String, text: String, force: Bool = false) -> String {
        AibSetup.command(["rules", "adopt", id, "--text", text, "--json"] + (force ? ["--force"] : []))
    }

    enum Dismissal: String, Sendable {
        /// These corrections stop counting; new ones can raise it again.
        case once
        /// A candidate like it is never raised again on this Mac.
        case reject
    }

    static func dismissCommand(id: String, _ how: Dismissal) -> String {
        AibSetup.command(["rules", "dismiss", id, "--\(how.rawValue)", "--json"])
    }

    /// nil when this aib has no `rules candidates` (older than 1.9.0) or the
    /// search failed: the Rules screen then shows no candidate line at all.
    static func list(in barrack: String, runner: Runner = liveRunner) async -> RuleCandidates? {
        let result = await runner(listCommand, barrack)
        return result.status == 0 ? AibJSON.parse(result.output, as: RuleCandidates.self) : nil
    }

    static func check(_ text: String, in barrack: String, runner: Runner = liveRunner) async -> RulesCheck? {
        let result = await runner(checkCommand(text), barrack)
        return result.status == 0 ? AibJSON.parse(result.output, as: RulesCheck.self) : nil
    }

    static func adopt(id: String, text: String, in barrack: String, runner: Runner = liveRunner) async -> Result<RuleAdopted, BarrackAdmin.Failure> {
        let result = await runner(adoptCommand(id: id, text: text), barrack)
        if result.status == 0, let adopted = AibJSON.parse(result.output, as: RuleAdopted.self) { return .success(adopted) }
        return .failure(BarrackAdmin.Failure(output: result.output, status: result.status))
    }

    static func dismiss(id: String, _ how: Dismissal, in barrack: String, runner: Runner = liveRunner) async -> Result<Void, BarrackAdmin.Failure> {
        let result = await runner(dismissCommand(id: id, how), barrack)
        return result.status == 0 ? .success(()) : .failure(BarrackAdmin.Failure(output: result.output, status: result.status))
    }

    /// The Learned line `aib rules adopt` writes, for the "다음 세션" preview.
    static func learnedLine(_ text: String, sources: [RuleCandidates.Source], date: Date = Date()) -> String {
        var seen = Set<String>()
        let sids = sources.map(\.sid).filter { seen.insert($0).inserted }
        // aib writes `date +%F`: the local day.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: date)
        return "- [\(day)] \(singleLine(text)) — source: \(sids.joined(separator: ", "))"
    }

    /// aib folds a rule to one line and trims it (`tr '\n\r' '  '`).
    static func singleLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// Local warnings for the edited text, before aib refuses it: over the
    /// per-bullet limit, or RULES.md over its ceiling once the line is in.
    /// `noCondition`: aib's answer for this text (`rules check`, else the
    /// candidate's own while the text is unchanged); nil says nothing.
    static func warnings(text: String, sources: [RuleCandidates.Source], budget: RuleCandidates.Budget,
                         noCondition: Bool? = nil) -> [String] {
        let bytes = singleLine(text).utf8.count
        var out: [String] = []
        if bytes > bulletLimit { out.append("\(bytes) bytes > \(bulletLimit) — 줄이세요(상세는 wiki 토픽으로 옮기고 포인터만)") }
        if noCondition == true { out.append(conditionWarning) }
        let after = budget.bytes + learnedLine(text, sources: sources).utf8.count + 1
        if after > budget.max { out.append("RULES.md가 상한을 넘습니다(\(after) > \(budget.max) bytes) — 은퇴할 규칙을 먼저 정리하세요") }
        return out
    }
}
