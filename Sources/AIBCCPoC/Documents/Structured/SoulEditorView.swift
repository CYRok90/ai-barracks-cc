import SwiftUI

/// SOUL.md as a form (v1 SoulFormEditor): the name line and the four
/// identity lists, plus aib 1.9.0's Purpose and Done Criteria when the file
/// has them. Saving goes through `SoulDocument.patch` (fail closed).
struct SoulEditorView: View {
    let original: String
    let onSave: (@escaping StructuredPatch) -> Void
    let onCancel: () -> Void
    @State private var data: SoulData
    @State private var error: String?
    private let blocked: [String]
    /// Purpose / Done Criteria absent (a SOUL.md from before aib 1.9.0).
    private let missing: [SoulDocument.Field]

    init(original: String, onSave: @escaping (@escaping StructuredPatch) -> Void, onCancel: @escaping () -> Void) {
        self.original = original
        self.onSave = onSave
        self.onCancel = onCancel
        let failures = SoulDocument.blocked(original)
        let absent = failures.filter { SoulDocument.addedFields.contains($0.field) && $0.reason == .sectionNotFound }.map(\.field)
        missing = absent
        blocked = failures.filter { !absent.contains($0.field) }.map(\.field.rawValue)
        _data = State(initialValue: SoulDocument.parse(original))
    }

    var body: some View {
        StructuredEditorFrame(blocked: blocked, error: error, onCancel: onCancel, onSave: save) {
            Section("Name") { TextField("Name", text: $data.name, prompt: Text("에이전트 이름")).labelsHidden() }
            if !missing.contains(.purpose) {
                Section {
                    TextField("Purpose", text: $data.purpose, prompt: Text("이 배럭이 무엇을 위해 있는지 한 줄로")).labelsHidden()
                } header: {
                    Text("Purpose")
                } footer: {
                    Text("에이전트가 세션마다 읽고, 요청이 이 목적에서 벗어나면 먼저 확인합니다.")
                        .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                }
            }
            BulletListSection(title: "Expertise", placeholder: "전문 분야", items: $data.expertise)
            BulletListSection(title: "Personality", placeholder: "성격·톤", items: $data.personality)
            BulletListSection(title: "Core Values", placeholder: "핵심 가치", items: $data.coreValues)
            BulletListSection(title: "Constraints", placeholder: "제약", items: $data.constraints)
            if !missing.contains(.doneCriteria) {
                BulletListSection(title: "Done Criteria", placeholder: "모든 작업에서 확인할 완료 기준", items: $data.doneCriteria)
            }
            if !missing.isEmpty {
                Section {
                    Text("이 SOUL.md에는 \(missing.map(\.rawValue).joined(separator: " · ")) 섹션이 없습니다 — aib sync(aib 1.9.0 이상)가 추가하면 여기서 편집할 수 있습니다.")
                        .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                }
            }
        }
    }

    private func save() {
        let cleaned = SoulData(name: StructuredEditing.singleLine(data.name).trimmingCharacters(in: .whitespaces),
                               expertise: StructuredEditing.cleaned(data.expertise),
                               personality: StructuredEditing.cleaned(data.personality),
                               coreValues: StructuredEditing.cleaned(data.coreValues),
                               constraints: StructuredEditing.cleaned(data.constraints),
                               purpose: StructuredEditing.singleLine(data.purpose).trimmingCharacters(in: .whitespaces),
                               doneCriteria: StructuredEditing.cleaned(data.doneCriteria))
        let patch = StructuredEditing.patch(original: original, mine: cleaned, parse: SoulDocument.parse, merge: SoulDocument.merge) { raw, data in
            SoulDocument.patch(raw, to: data).mapError { StructuredEditing.ambiguous($0.field.rawValue, $0.reason) }
        }
        submit(patch)
    }

    /// Checks the patch on the text the form was opened on, then hands it
    /// to the document view (which owns the conflict check).
    private func submit(_ patch: @escaping StructuredPatch) {
        if case let .failure(failure) = patch(original) {
            error = failure.message
            return
        }
        error = nil
        onSave(patch)
    }
}
