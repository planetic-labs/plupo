import Foundation

extension ExtensionAPI {
    // Only inspect ordinary shebangs. Never invoke an interpreter to probe its version.
    static func checkInterpreter(_ script: URL, path: String? = ProcessInfo.processInfo.environment["PATH"]) throws {
        let handle = try FileHandle(forReadingFrom: script)
        defer { try? handle.close() }
        let bytes = try handle.read(upToCount: 1024) ?? Data()
        let line = bytes.prefix { $0 != 10 }
        guard line.count < 1024, line.starts(with: [35, 33]),
              let header = String(bytes: line.dropFirst(2), encoding: .utf8),
              let first = header.split(whereSeparator: \.isWhitespace).first, first.hasPrefix("/")
        else { throw Failure.manifest("execution.entrypoint (#!)") }

        // A sandbox denial is inconclusive. NSUserUnixTask runs with different access.
        func unavailable(_ candidate: String) -> Bool {
            var info = stat()
            guard stat(candidate, &info) == 0 else { return errno == ENOENT || errno == ENOTDIR }
            return (info.st_mode & S_IFMT) != S_IFREG || info.st_mode & 0o111 == 0
        }

        let interpreter = String(first)
        if unavailable(interpreter) { throw Failure.interpreter(interpreter) }
        guard interpreter == "/usr/bin/env" else { return }
        let args = header.split(whereSeparator: \.isWhitespace).dropFirst()
        guard let command = args.first else { throw Failure.manifest("execution.entrypoint (#!)") }
        // env options, assignments and relative paths depend on the execution environment.
        guard !command.hasPrefix("-"), !command.contains("=") else { return }
        let name = String(command)
        if name.hasPrefix("/") {
            if unavailable(name) { throw Failure.interpreter(name) }
        } else if !name.contains("/"), let path {
            let folders = path.components(separatedBy: ":")
            if folders.allSatisfy({ $0.hasPrefix("/") && unavailable($0 + "/" + name) }) {
                throw Failure.interpreter(name)
            }
        }
    }

    private final class Completion {
        var result: Result<Void, Error>?
    }

    // Start synchronously while the input descriptor is still open.
    private static func start(_ task: NSUserUnixTask, completion: Completion) {
        task.execute(withArguments: []) { error in
            Task { @MainActor in
                if let error { completion.result = .failure(error) }
                else { completion.result = .success(()) }
            }
        }
    }

    // Anonymous input avoids blocking on scripts that never read stdin. Poll stdout
    // without blocking the main actor or retaining unbounded data from a script.
    static func exchange(executable: URL, request: Input, context: ActionContext?,
                         timeout: Duration) async throws -> Reply {
        try Task.checkCancellation()
        let input = try JSONEncoder().encode(request)
        guard input.count <= limit else { throw Failure.size }
        let task: NSUserUnixTask
        do { task = try NSUserUnixTask(url: executable) }
        catch { throw Failure.launch }
        guard let file = tmpfile() else { throw CocoaError(.fileWriteUnknown) }
        defer { fclose(file) }
        let handle = FileHandle(fileDescriptor: fileno(file), closeOnDealloc: false)
        try handle.write(contentsOf: input)
        try handle.seek(toOffset: 0)
        task.standardInput = handle
        let pipe = Pipe()
        let reader = pipe.fileHandleForReading
        defer { try? reader.close(); try? pipe.fileHandleForWriting.close() }
        task.standardOutput = pipe.fileHandleForWriting
        let fd = reader.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { throw CocoaError(.fileReadUnknown) }
        let completion = Completion()
        let deadline = ContinuousClock.now.advanced(by: timeout)
        try Task.checkCancellation()
        start(task, completion: completion)
        var stream = ResponseStream()
        // Bound work per main-actor turn even when stdout is continuously readable.
        var bytes = Data(count: 8192)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let count = bytes.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                try stream.append(bytes.prefix(count), context: context)
                await Task.yield()
            } else if count < 0 && errno != EAGAIN && errno != EINTR {
                throw CocoaError(.fileReadUnknown)
            } else if let status = completion.result {
                if case .failure = status { throw Failure.launch }
                return try stream.finish(context: context)
            } else {
                try await Task.sleep(for: .milliseconds(15))
            }
        }
        throw Failure.timeout
    }
}
