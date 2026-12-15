import Foundation

/// Registering and unregistering barracks through aib (v1 create_barrack,
/// remove_barrack, refresh_barracks). The registry file changes and the
/// workspace's registry watcher picks the new list up.
enum BarrackAdmin {
    struct Outcome: Equatable {
        let ok: Bool
        let output: String
    }

    /// A JSON command that did not give its JSON: an older aib, or an error.
    struct Failure: Error, Equatable {
        let output: String
        let status: Int32
        /// The installed aib lacks the command or option (older than 1.9.0).
        var isOldAib: Bool {
            ["Unknown option", "Unknown flag", "Unknown command", "Usage: aib barracks"].contains { output.contains($0) }
        }
        var message: String {
            if status == AppConstants.ChildProcess.unknownStatus { return "시간 초과" }
            if isOldAib { return "설치된 aib가 이 기능을 모릅니다 — aib \(AibSetup.minimumAib) 이상으로 업데이트하세요" }
            let last = AibJSON.lastLine(output)
            return last.isEmpty ? "종료 코드 \(status)" : last
        }
    }

    /// A new barrack with the sheet's choices: `aib init <path> --purpose …
    /// --done … --approval … --claude-memory …`. Since aib 1.8.1 init does
    /// sync's part too (GROWTH.md, docs/, the default skills, the version),
    /// so the result is the same as the CLI's (RFC v1.9 §8.2).
    static func create(at path: String, options: InitOptions, environment: [String: String] = [:]) async -> Outcome {
        await aibCommand(AibSetup.initCommand(path: path, options: options, dryRun: false), environment: environment)
    }

    /// aib older than 1.9.0 (no init options): `aib init <path>` then
    /// `aib sync <path>`, as 2.5 did — init scaffolds the missing core files
    /// (existing ones are skipped), registers the barrack and makes sure the
    /// Claude Code / Gemini CLI hooks are in their settings; sync adds what
    /// an older init left out (GROWTH.md, docs/, the default skills).
    static func create(at path: String, environment: [String: String] = [:]) async -> Outcome {
        let quoted = AgentLauncher.shellQuote(path)
        let initialized = await aib("init \(quoted)", environment: environment)
        guard initialized.ok else { return initialized }
        let synced = await aib("sync \(quoted)", environment: environment)
        return Outcome(ok: synced.ok, output: initialized.output + "\n" + synced.output)
    }

    /// An existing barrack into the list only: `aib barracks add <path>
    /// --json` changes no project file (RFC v1.9 §8.3) and reports the
    /// purpose and approval it found, with where each came from.
    static func register(_ path: String, environment: [String: String] = [:]) async -> Result<BarrackAddResult, Failure> {
        let result = await AibWriteQueue.run {
            await AibSetup.liveRunner(AibSetup.addCommand(path: path), NSHomeDirectory(), environment)
        }
        if result.status == 0, let added = AibJSON.parse(result.output, as: BarrackAddResult.self) { return .success(added) }
        return .failure(Failure(output: result.output, status: result.status))
    }

    /// `aib sync [--growth-policy] .` in the barrack, after its preview.
    /// `growthPolicy` switches GROWTH.md's two correction rows to the 1.9.0
    /// policy (the user's file: sync never does that by itself).
    static func sync(_ barrack: String, growthPolicy: Bool, environment: [String: String] = [:]) async -> Outcome {
        let command = AibSetup.syncCommand(dryRun: false, growthPolicy: growthPolicy)
        let result = await AibWriteQueue.run { await AibSetup.liveRunner(command, barrack, environment) }
        return Outcome(ok: result.status == 0, output: MaintenanceScanner.lines(result.output).joined(separator: "\n"))
    }

    /// `aib barracks remove <path>`: unregisters only; no file is deleted.
    static func remove(_ path: String, environment: [String: String] = [:]) async -> Outcome {
        await aib("barracks remove \(AgentLauncher.shellQuote(path))", environment: environment)
    }

    /// `aib barracks refresh`: re-reads every barrack's metadata and drops
    /// entries whose directory is gone.
    static func refresh(environment: [String: String] = [:]) async -> Outcome {
        await aib("barracks refresh", environment: environment)
    }

    /// Files `aib init` creates when missing, shown before it runs.
    static let scaffold = "SESSIONS.md, sessions/, wiki/, SOUL.md, RULES.md, GROWTH.md, agent.yaml, CLAUDE.md·AGENTS.md·GEMINI.md, docs/, skills/council, .gitignore"

    private static func aib(_ arguments: String, environment: [String: String]) async -> Outcome {
        await aibCommand("aib \(arguments)", environment: environment)
    }

    /// A whole command line (already quoted); writes go one at a time.
    private static func aibCommand(_ command: String, environment: [String: String]) async -> Outcome {
        await AibWriteQueue.run { await unqueued(command, environment: environment) }
    }

    private static func unqueued(_ command: String, environment: [String: String]) async -> Outcome {
        let result = await ProcessOutput.runWithStatus(URL(fileURLWithPath: "/bin/zsh"), UserShell.loginArguments(command),
                                                       in: NSHomeDirectory(), environment: environment)
        let output = MaintenanceScanner.lines(result.output).joined(separator: "\n")
        return Outcome(ok: result.status == 0, output: output)
    }
}
