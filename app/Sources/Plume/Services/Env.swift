import Foundation

/// Apps opened from Finder start with a bare PATH (/usr/bin:/bin…), so they can't see tools installed with
/// npm, nvm, Homebrew or the Claude installer. Plume asks the user's login shell for its PATH once (like
/// T3 Code and VS Code do), caches it, and adds the usual install locations on top.
enum Env {
    static let commonDirs = [
        "~/.local/bin", "~/.claude/local", "/opt/homebrew/bin", "/usr/local/bin",
        "~/.npm-global/bin", "~/.bun/bin", "~/.volta/bin", "~/.cargo/bin",
        "/usr/bin", "/bin", "/usr/sbin", "/sbin",
    ]

    private static let lock = NSLock()
    private static var _path: String = {
        let cached = Prefs.string(Prefs.loginPath)
        return merge(cached.isEmpty ? (ProcessInfo.processInfo.environment["PATH"] ?? "") : cached)
    }()

    static var path: String {
        lock.lock(); defer { lock.unlock() }
        return _path
    }

    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = path
        env["NO_COLOR"] = "1"
        env["TERM"] = "dumb"
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        return env
    }

    /// A private, empty folder the CLIs run in, so they never pick up a project's CLAUDE.md or AGENTS.md.
    static let workDirectory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("app.plume.mac/work", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Reads PATH from the user's interactive login shell (loads .zprofile and .zshrc, where nvm lives).
    /// Blocking, up to a few seconds: call it off the main thread.
    static func refreshFromLoginShell() {
        let shell = userShell
        let marker = "__PLUME_PATH__"
        let script = "printf '\(marker)%s\(marker)' \"$PATH\""
        var found: String?
        for args in [["-i", "-l", "-c", script], ["-l", "-c", script]] {
            let r = Shell.run(shell, args, cwd: URL(fileURLWithPath: Shell.home),
                              env: ProcessInfo.processInfo.environment, timeout: 6)
            let parts = r.stdout.components(separatedBy: marker)
            if parts.count >= 3, !parts[1].isEmpty { found = parts[1]; break }
        }
        guard let found else { return }
        Prefs.set(found, Prefs.loginPath)
        lock.lock()
        _path = merge(found)
        lock.unlock()
    }

    static var userShell: String {
        if let pw = getpwuid(getuid()), let sh = pw.pointee.pw_shell {
            let s = String(cString: sh)
            if FileManager.default.isExecutableFile(atPath: s) { return s }
        }
        return "/bin/zsh"
    }

    /// Finds an executable on the PATH above.
    static func which(_ name: String) -> String? {
        for dir in path.split(separator: ":") {
            let candidate = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    static func merge(_ base: String) -> String {
        var seen = Set<String>()
        var out: [String] = []
        for dir in base.split(separator: ":").map(String.init) + commonDirs.map(Shell.expand) where !dir.isEmpty {
            if seen.insert(dir).inserted { out.append(dir) }
        }
        return out.joined(separator: ":")
    }
}
