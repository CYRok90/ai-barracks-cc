import Foundation

/// CommandCenter 2.7 with aib 1.11 (ai-barracks docs/rfcs/v1.11-default-skills.md):
/// aib's default skills (managed_skills in the sync preview) and starting learning mode.
/// The 1.11 JSON below is real `aib sync --dry-run --json` output, shortened.
@MainActor
enum LearningModeTests {
    static func run() -> [TestResult] { [managedSkills()] }

    static let sync111 = #"{"schema":1,"kind":"sync","target":"/t/b1","barrack_exists":true,"files":[{"action":"keep","path":"skills/council/SKILL.md"},{"action":"keep","path":"skills/learning-mode/SKILL.md"}],"summary":{"create":0,"update":0,"keep":2},"managed_skills":[{"path":"skills/council/SKILL.md","status":"modified"},{"path":"skills/learning-mode/SKILL.md","status":"current"}],"soul":{"done_criteria":[],"purpose":null},"agent":{"description":"","approval":"risky"},"claude_settings":null,"claude_settings_changed":false,"growth_policy":{"current":"corrections","after":"corrections","update_available":false},"prompt_preview":{"policy_line":"[AIB POLICY] 실행 전 승인: 위험한 작업만","protocol":""}}"#

    /// SK-03a: 1.11 managed_skills decode (and 1.10 JSON without them still does);
    /// the Skills line says whether aib still updates a default skill.
    static func managedSkills() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        if let p = AibJSON.parse(sync111, as: AibPreview.self) {
            let council = p.managedSkills?.first { $0.path == "skills/council/SKILL.md" }
            let learning = p.managedSkills?.first { $0.path == "skills/learning-mode/SKILL.md" }
            if council?.isModified != true || learning?.isModified != false || learning?.status != "current" {
                failures.append("1.11 values \(String(describing: p.managedSkills))")
            }
        } else { failures.append("1.11 decode") }
        if let old = AibJSON.parse(WorkingStyleTests.syncPreview, as: AibPreview.self) {
            if old.managedSkills != nil { failures.append("1.10 JSON has managedSkills") }
        } else { failures.append("1.10 decode") }
        if SkillNote.text(seeded: true, modified: false) != "aib 기본 skill — aib sync가 새 판으로 갱신합니다. 편집하면 그 뒤로는 갱신하지 않습니다" {
            failures.append("seeded text")
        }
        if SkillNote.text(seeded: true, modified: true) != "고친 사본 · aib가 갱신하지 않음 — aib 판으로 되돌리려면 파일을 지우고 aib sync" {
            failures.append("modified text")
        }
        if SkillNote.text(seeded: false, modified: false) != nil { failures.append("user skill has a note") }
        return .make("SK-03a", "aib 1.11 기본 스킬 상태(managed_skills) 해석 · 1.10 JSON 호환 · Skills 안내 문구",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }
}
