import Foundation

/// Port of CC v1.6.1 `soulDocument.ts`: SOUL.md as a name line and four
/// managed bullet lists under H2 headings. Only changed fields are patched;
/// comments, custom sections and fenced code stay byte-identical, and an
/// ambiguous shape fails closed.
///
/// aib 1.9.0 adds `## Purpose` (one line: what the barrack is for) and
/// `## Done Criteria` (bullets every task is checked against). A SOUL.md
/// made before has neither until `aib sync` adds them.
struct SoulData: Equatable {
    var name = ""
    var expertise: [String] = []
    var personality: [String] = []
    var coreValues: [String] = []
    var constraints: [String] = []
    var purpose = ""
    var doneCriteria: [String] = []
}

enum SoulDocument {
    enum Field: String, CaseIterable {
        case name = "Name", expertise = "Expertise", personality = "Personality"
        case coreValues = "Core Values", constraints = "Constraints"
        case purpose = "Purpose", doneCriteria = "Done Criteria"
    }

    static let listFields: [Field] = [.expertise, .personality, .coreValues, .constraints, .doneCriteria]
    /// Sections aib 1.9.0 added: missing in an older SOUL.md (not an error).
    static let addedFields: [Field] = [.purpose, .doneCriteria]
    /// The template's Purpose line, which means "not set yet".
    static let purposePlaceholder = "(미정"

    struct Failure: Error, Equatable {
        let field: Field
        let reason: MarkdownPatch.Failure
    }

    static func parse(_ raw: String) -> SoulData {
        var data = SoulData()
        for section in MarkdownPatch.sections(raw) where section.level == 2 {
            switch section.heading.flatMap(Field.init(rawValue:)) {
            case .name: data.name = managedLine(section.raw).map { MarkdownPatch.stripEol($0.line).trimmingCharacters(in: .whitespaces) } ?? ""
            case .purpose:
                let line = managedLine(section.raw).map { MarkdownPatch.stripEol($0.line).trimmingCharacters(in: .whitespaces) } ?? ""
                data.purpose = line.hasPrefix(purposePlaceholder) ? "" : line
            case .doneCriteria: data.doneCriteria = MarkdownPatch.managedBullets(section.raw)
            case .expertise: data.expertise = MarkdownPatch.managedBullets(section.raw)
            case .personality: data.personality = MarkdownPatch.managedBullets(section.raw)
            case .coreValues: data.coreValues = MarkdownPatch.managedBullets(section.raw)
            case .constraints: data.constraints = MarkdownPatch.managedBullets(section.raw)
            case nil: break
            }
        }
        return data
    }

    static func patch(_ raw: String, to next: SoulData) -> Result<String, Failure> {
        let previous = parse(raw)
        var current = raw
        for field in [Field.name, .purpose] where line(previous, field) != line(next, field) {
            switch patchLine(current, field, line(next, field)) {
            case let .success(updated): current = updated
            case let .failure(reason): return .failure(Failure(field: field, reason: reason))
            }
        }
        for field in listFields where list(previous, field) != list(next, field) {
            let result = MarkdownPatch.patchListSection(current, level: 2, heading: field.rawValue,
                                                        old: list(previous, field), new: list(next, field))
            switch result {
            case let .success(updated): current = updated
            case let .failure(reason): return .failure(Failure(field: field, reason: reason))
            }
        }
        return .success(current)
    }

    /// Fields the form cannot save in this file (probed with a dummy edit).
    static func blocked(_ raw: String) -> [Failure] {
        Field.allCases.compactMap { field in
            var probe = parse(raw)
            switch field {
            case .name: probe.name += "probe"
            case .expertise: probe.expertise.append("probe")
            case .personality: probe.personality.append("probe")
            case .coreValues: probe.coreValues.append("probe")
            case .constraints: probe.constraints.append("probe")
            case .purpose: probe.purpose += "probe"
            case .doneCriteria: probe.doneCriteria.append("probe")
            }
            if case let .failure(failure) = patch(raw, to: probe) { return failure }
            return nil
        }
    }

    static func merge(base: SoulData, mine: SoulData, theirs: SoulData) -> SoulData? {
        guard let name = StructuredEditing.pick(base.name, mine.name, theirs.name),
              let expertise = StructuredEditing.pick(base.expertise, mine.expertise, theirs.expertise),
              let personality = StructuredEditing.pick(base.personality, mine.personality, theirs.personality),
              let coreValues = StructuredEditing.pick(base.coreValues, mine.coreValues, theirs.coreValues),
              let constraints = StructuredEditing.pick(base.constraints, mine.constraints, theirs.constraints),
              let purpose = StructuredEditing.pick(base.purpose, mine.purpose, theirs.purpose),
              let doneCriteria = StructuredEditing.pick(base.doneCriteria, mine.doneCriteria, theirs.doneCriteria) else { return nil }
        return SoulData(name: name, expertise: expertise, personality: personality, coreValues: coreValues, constraints: constraints,
                        purpose: purpose, doneCriteria: doneCriteria)
    }

    static func list(_ data: SoulData, _ field: Field) -> [String] {
        switch field {
        case .name: [data.name]
        case .purpose: [data.purpose]
        case .doneCriteria: data.doneCriteria
        case .expertise: data.expertise
        case .personality: data.personality
        case .coreValues: data.coreValues
        case .constraints: data.constraints
        }
    }

    /// The one-line fields (Name, Purpose).
    private static func line(_ data: SoulData, _ field: Field) -> String {
        field == .purpose ? data.purpose : data.name
    }

    /// First non-blank, non-comment line after the heading, outside fences.
    private static func managedLine(_ sectionRaw: String) -> (index: Int, line: String)? {
        var fence = MarkdownPatch.Fence()
        for (index, line) in MarkdownPatch.splitLines(sectionRaw).enumerated().dropFirst() {
            let content = MarkdownPatch.stripEol(line)
            if fence.consume(content) || fence.inside { continue }
            let trimmed = content.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("<!--") { continue }
            return (index, line)
        }
        return nil
    }

    /// Name or Purpose: the section's first line replaced, removed (empty),
    /// or added under the heading. A Purpose still on the template's
    /// placeholder is that line: setting one replaces it.
    private static func patchLine(_ raw: String, _ field: Field, _ name: String) -> Result<String, MarkdownPatch.Failure> {
        let all = MarkdownPatch.sections(raw)
        let index: Int
        switch MarkdownPatch.uniqueSection(all, level: 2, heading: field.rawValue) {
        case let .success(found): index = found
        case let .failure(failure): return .failure(failure)
        }
        var lines = MarkdownPatch.splitLines(all[index].raw)
        if let managed = managedLine(all[index].raw) {
            if name.isEmpty {
                lines.remove(at: managed.index)
            } else {
                lines[managed.index] = name + MarkdownPatch.lineEol(managed.line)
            }
        } else {
            guard !name.isEmpty else { return .success(raw) }
            let eol = MarkdownPatch.detectEol(raw)
            lines = [MarkdownPatch.headingLine(lines, eol), name + eol] + Array(lines.dropFirst())
        }
        return .success(MarkdownPatch.replacing(all, at: index, lines: lines))
    }
}
