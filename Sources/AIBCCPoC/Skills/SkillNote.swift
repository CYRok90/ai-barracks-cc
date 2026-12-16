import Foundation

/// The one line above a skill in Skills: whether aib still updates it.
enum SkillNote {
    static func text(seeded: Bool, modified: Bool) -> String? {
        guard seeded else { return nil }
        if modified { return "고친 사본 · aib가 갱신하지 않음 — aib 판으로 되돌리려면 파일을 지우고 aib sync" }
        return "aib 기본 skill — aib sync가 새 판으로 갱신합니다. 편집하면 그 뒤로는 갱신하지 않습니다"
    }
}
