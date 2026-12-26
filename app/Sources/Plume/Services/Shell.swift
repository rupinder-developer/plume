import Foundation

struct ShellResult {
    let status: Int32
    let stdout: String
    let stderr: String

    var ok: Bool { status == 0 }
    var out: String { stdout.trimmingCharacters(in: .whitespacesAndNewlines) }
    var err: String { stderr.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Runs command-line tools directly (no shell), so arguments are never re-parsed.
enum Shell {
    static var home: String {
        if let h = ProcessInfo.processInfo.environment["HOME"], !h.isEmpty { return h }
        return FileManager.default.homeDirectoryForCurrentUser.path
    }

    /// Runs a tool to completion. Safe to call off the main thread.
    @discardableResult
    static func run(
        _ executable: String,
        _ arguments: [String],
        stdin: String? = nil,
        cwd: URL? = nil,
        env: [String: String]? = nil,
        timeout: TimeInterval = 60
    ) -> ShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = cwd ?? Env.workDirectory
        process.environment = env ?? Env.environment

        let outPipe = Pipe(), errPipe = Pipe(), inPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = stdin == nil ? FileHandle.nullDevice : inPipe

        do { try process.run() } catch {
            return ShellResult(status: -1, stdout: "", stderr: error.localizedDescription)
        }
        if let stdin {
            try? inPipe.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
            try? inPipe.fileHandleForWriting.close()
        }

        // Read both pipes concurrently so a full buffer can never block the child.
        var outData = Data(), errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { outData = outPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter()
        DispatchQueue.global().async { errData = errPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }

        let deadline = DispatchTime.now() + timeout
        DispatchQueue.global().async {
            if group.wait(timeout: deadline) == .timedOut, process.isRunning { process.terminate() }
        }
        process.waitUntilExit()
        group.wait()

        return ShellResult(
            status: process.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self)
        )
    }

    /// Runs a tool and streams its standard output line by line. Cancelling the stream stops the tool.
    /// A non-zero exit ends the stream with `ProcessError` carrying the tool's error output.
    static func lines(
        _ executable: String,
        _ arguments: [String],
        stdin: String? = nil,
        cwd: URL? = nil
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.currentDirectoryURL = cwd ?? Env.workDirectory
            process.environment = Env.environment

            let outPipe = Pipe(), errPipe = Pipe(), inPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe
            process.standardInput = stdin == nil ? FileHandle.nullDevice : inPipe

            let state = LineState()
            let queue = DispatchQueue(label: "plume.process.lines")

            func finishIfDone() {
                guard state.outClosed, state.errClosed, state.exited, !state.finished else { return }
                state.finished = true
                if !state.buffer.isEmpty {
                    continuation.yield(String(decoding: state.buffer, as: UTF8.self))
                    state.buffer.removeAll()
                }
                if state.status == 0 || state.cancelled {
                    continuation.finish()
                } else {
                    let message = String(decoding: state.errData, as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.finish(throwing: ProcessError(status: state.status, message: message))
                }
            }

            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                queue.async {
                    if data.isEmpty {
                        handle.readabilityHandler = nil
                        state.outClosed = true
                        finishIfDone()
                        return
                    }
                    state.buffer.append(data)
                    while let newline = state.buffer.firstIndex(of: 0x0A) {
                        let line = state.buffer[state.buffer.startIndex..<newline]
                        continuation.yield(String(decoding: line, as: UTF8.self))
                        state.buffer.removeSubrange(state.buffer.startIndex...newline)
                    }
                }
            }
            errPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                queue.async {
                    if data.isEmpty {
                        handle.readabilityHandler = nil
                        state.errClosed = true
                        finishIfDone()
                    } else if state.errData.count < 64_000 {
                        state.errData.append(data)
                    }
                }
            }
            process.terminationHandler = { p in
                queue.async {
                    state.exited = true
                    state.status = p.terminationStatus
                    finishIfDone()
                }
            }
            continuation.onTermination = { reason in
                if case .cancelled = reason {
                    queue.async { state.cancelled = true }
                    if process.isRunning { process.terminate() }
                }
            }

            do {
                try process.run()
            } catch {
                continuation.finish(throwing: ProcessError(status: -1, message: error.localizedDescription))
                return
            }
            if let stdin {
                DispatchQueue.global().async {
                    try? inPipe.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
                    try? inPipe.fileHandleForWriting.close()
                }
            }
        }
    }

    /// Starts a tool, writes `send` to it while keeping its input open, and reads its output lines
    /// until `answer` returns a value. Then stops the tool. nil if it exits or times out first. Blocking.
    static func ask<T>(
        _ executable: String,
        _ arguments: [String],
        send: String,
        timeout: TimeInterval = 20,
        answer: (String) -> T?
    ) -> T? {
        var found: T?
        converse(executable, arguments, send: send, timeout: timeout) { line in
            found = answer(line)
            return found == nil ? .wait : .done
        }
        return found
    }

    /// What to do after reading a line in `converse`.
    enum Reply: Equatable { case wait, send(String), done }

    /// Like `ask`, for tools that need several questions: `reply` can send more input after each line.
    /// Returns when `reply` says done, or when the tool exits or times out.
    static func converse(
        _ executable: String,
        _ arguments: [String],
        send: String,
        timeout: TimeInterval = 20,
        reply: (String) -> Reply
    ) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = Env.workDirectory
        process.environment = Env.environment
        let inPipe = Pipe(), outPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return }
        // Some tools exit as soon as their input closes, before answering, so it stays open until the end.
        try? inPipe.fileHandleForWriting.write(contentsOf: Data(send.utf8))

        let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        defer {
            timer.cancel()
            try? inPipe.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
        }

        let reader = outPipe.fileHandleForReading
        var buffer = Data()
        while true {
            let chunk = reader.availableData
            if chunk.isEmpty { return }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
                buffer.removeSubrange(buffer.startIndex...newline)
                switch reply(line) {
                case .wait: break
                case .send(let more): try? inPipe.fileHandleForWriting.write(contentsOf: Data(more.utf8))
                case .done: return
                }
            }
        }
    }

    /// Expands a leading `~` to the home directory.
    static func expand(_ path: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + String(path.dropFirst(1)) }
        return path
    }

    /// Replaces the home directory with `~` for display.
    static func abbreviate(_ path: String) -> String {
        let h = home
        if path == h { return "~" }
        if path.hasPrefix(h + "/") { return "~" + path.dropFirst(h.count) }
        return path
    }
}

private final class LineState: @unchecked Sendable {
    var buffer = Data()
    var errData = Data()
    var outClosed = false
    var errClosed = false
    var exited = false
    var finished = false
    var cancelled = false
    var status: Int32 = 0
}

struct ProcessError: LocalizedError {
    let status: Int32
    let message: String
    var errorDescription: String? {
        let last = message.split(separator: "\n").last.map(String.init) ?? ""
        return last.isEmpty ? "The command stopped with code \(status)." : last
    }
}
