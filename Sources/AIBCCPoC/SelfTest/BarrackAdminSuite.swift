import Foundation

/// Barrack add/remove through the real aib (v1 create/remove/refresh) with
/// its registry and the CLI settings `aib init` edits (Claude/Gemini hooks)
/// redirected to temp files; the user's copies must be byte-identical after.
@MainActor
struct BarrackAdminSuite {
    func run() async -> TestResult {
        let start = ContinuousClock.now
        let userFiles = ["/.aib/barracks.json", "/.claude/settings.json", "/.gemini/settings.json"].map { URL(fileURLWithPath: NSHomeDirectory() + $0) }
        let before = userFiles.map { try? Data(contentsOf: $0) }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-admin-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let registry = scratch.appendingPathComponent("barracks.json")
        try? Data("[]".utf8).write(to: registry)
        // aib never registers temp paths unless forced; the registry is ours.
        let environment = ["AIB_REGISTRY": registry.path, "AIB_REGISTER_FORCE": "1",
                           "AIB_CLAUDE_SETTINGS": scratch.appendingPathComponent("claude-settings.json").path,
                           "AIB_GEMINI_SETTINGS": scratch.appendingPathComponent("gemini-settings.json").path]
        let barrack = scratch.appendingPathComponent("new_barrack")
        var failures: [String] = []
        let created = await BarrackAdmin.create(at: barrack.path, environment: environment)
        let registered = { BarrackRegistry.load(from: registry.path).map { URL(fileURLWithPath: $0.path).standardizedFileURL.path } }
        let path = barrack.resolvingSymlinksInPath().path
        if !created.ok { failures.append("init: \(created.output.suffix(120))") }
        for file in ["agent.yaml", "SOUL.md", "RULES.md", "GROWTH.md", "sessions", "CLAUDE.md", "skills/council/SKILL.md"]
        where !FileManager.default.fileExists(atPath: barrack.appendingPathComponent(file).path) { failures.append("scaffold \(file)") }
        if !registered().contains(where: { $0.hasSuffix("/new_barrack") }) { failures.append("registered \(registered())") }
        if !(await BarrackAdmin.refresh(environment: environment)).ok { failures.append("refresh") }
        let removed = await BarrackAdmin.remove(barrack.path, environment: environment)
        if !removed.ok || registered().contains(where: { $0.hasSuffix("/new_barrack") }) { failures.append("remove \(registered())") }
        if !FileManager.default.fileExists(atPath: barrack.appendingPathComponent("agent.yaml").path) { failures.append("remove deleted files") }
        for (file, old) in zip(userFiles, before) where (try? Data(contentsOf: file)) != old { failures.append("USER FILE CHANGED \(file.path)") }
        return .make("BA-01a", "배럭 추가(aib init+sync: 다른 배럭과 같은 파일·등록)·새로 고침·제거(목록만, 파일 유지) · 사용자 레지스트리·CLI 설정 무변경",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | "), "path": path], startedAt: start)
    }

    /// BS-01b: a barrack made with options through the real aib (1.9.0) has
    /// them in SOUL.md, agent.yaml and its .claude/settings.json; adding it
    /// again from the list changes no file of it.
    func setupOptions() async -> TestResult {
        let start = ContinuousClock.now
        let userFiles = ["/.aib/barracks.json", "/.aib/defaults.json", "/.claude/settings.json"].map { URL(fileURLWithPath: NSHomeDirectory() + $0) }
        let before = userFiles.map { try? Data(contentsOf: $0) }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-setup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let registry = scratch.appendingPathComponent("barracks.json")
        try? Data("[]".utf8).write(to: registry)
        let environment = ["AIB_REGISTRY": registry.path, "AIB_REGISTER_FORCE": "1",
                           "AIB_CLAUDE_SETTINGS": scratch.appendingPathComponent("claude-settings.json").path,
                           "AIB_GEMINI_SETTINGS": scratch.appendingPathComponent("gemini-settings.json").path]
        let barrack = scratch.appendingPathComponent("options_barrack")
        var failures: [String] = []
        let options = InitOptions(purpose: "데이터 파이프라인 운영", done: ["쿼리 결과를 확인했다"], approval: .all, claudeMemory: "off")
        let created = await BarrackAdmin.create(at: barrack.path, options: options, environment: environment)
        if !created.ok {
            let old = BarrackAdmin.Failure(output: created.output, status: 1).isOldAib
            return .make("BS-01b", "배럭 만들기 옵션(실제 aib)", status: old ? .unverified : .fail, cause: old ? .wrapper : .app,
                         evidence: ["output": String(created.output.suffix(200))], startedAt: start)
        }
        let read = { (file: String) in (try? String(contentsOf: barrack.appendingPathComponent(file), encoding: .utf8)) ?? "" }
        let soul = SoulDocument.parse(read("SOUL.md"))
        if soul.purpose != options.purpose || soul.doneCriteria != options.done { failures.append("SOUL \(soul.purpose) \(soul.doneCriteria)") }
        if Approval.of(barrackPath: barrack.path) != .all { failures.append("agent.yaml approval") }
        let settings = (try? JSONSerialization.jsonObject(with: Data(read(".claude/settings.json").utf8))) as? [String: Any]
        if (settings?["permissions"] as? [String: Any])?["defaultMode"] as? String != "plan" || settings?["autoMemoryEnabled"] as? Bool != false {
            failures.append("claude settings \(read(".claude/settings.json"))")
        }
        let snapshot = { () -> [String: Data] in
            var out: [String: Data] = [:]
            let walker = FileManager.default.enumerator(at: barrack, includingPropertiesForKeys: [.isRegularFileKey])
            while let url = walker?.nextObject() as? URL {
                let relative = String(url.path.dropFirst(barrack.path.count))
                guard !relative.hasPrefix("/sessions/"), (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                out[relative] = try? Data(contentsOf: url)
            }
            return out
        }
        let files = snapshot()
        switch await BarrackAdmin.register(barrack.path, environment: environment) {
        case .success(let added):
            if !added.registered || added.filesChanged != 0 || added.approval.value != .all || added.purpose.value != options.purpose {
                failures.append("add result")
            }
        case .failure(let failure): failures.append("add: \(failure.message)")
        }
        if snapshot() != files { failures.append("add changed barrack files") }
        for (file, old) in zip(userFiles, before) where (try? Data(contentsOf: file)) != old { failures.append("USER FILE CHANGED \(file.path)") }
        return .make("BS-01b", "배럭 만들기 옵션(실제 aib): 목적·완료 기준 → SOUL, 실행 전 승인 all → agent.yaml·Claude plan mode, 자동 메모리 끔 · 목록에 등록은 파일 무변경",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }
}
