import Foundation

/// Runs the bundled, isolated Python/Scrapling parser. No runtime downloads or user Python needed.
enum ScraplingBridge {
    private static var resourceRoot: URL {
        #if SWIFT_PACKAGE
        let packaged = Bundle.main.resourceURL.flatMap { Bundle(url: $0.appendingPathComponent("Ghostbar_Ghostbar.bundle")) }
        return (packaged ?? Bundle.module).resourceURL!.appendingPathComponent("Scrapling")
        #else
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Scrapling")
        #endif
    }

    static var python: URL {
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        if let resources = Bundle.main.resourceURL,
           Bundle.main.bundleURL.pathExtension == "app" {
            return resources.appendingPathComponent("ScraplingRuntime/\(arch)/bin/python3.12")
        }
        // Development/check binaries only; packaged apps never fall back to the checkout.
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return checkout.appendingPathComponent(".build/scrapling-runtime/\(arch)/bin/python3.12")
    }

    static func parse(_ data: Data, mode: String) async throws -> [String: Any] {
        let running = RunningWebProcess()
        return try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try perform(data, mode: mode, running: running) })
                }
            }
        }, onCancel: { running.cancel() })
    }

    private static func perform(_ data: Data, mode: String, running: RunningWebProcess) throws -> [String: Any] {
        guard data.count <= PublicWebLoader.byteLimit else { throw WebSearchError("The web page exceeds the 2 MiB extraction limit.") }
        guard FileManager.default.isExecutableFile(atPath: python.path) else {
            throw WebSearchError("The bundled Scrapling runtime is missing. Reinstall Ghostbar; source builds must prepare the search runtime first.")
        }
        let input = try JSONSerialization.data(withJSONObject: ["mode": mode, "html_base64": data.base64EncodedString()])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ghostbar-scrapling-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let inputURL = directory.appendingPathComponent("input.json")
        try input.write(to: inputURL)
        let inputHandle = try FileHandle(forReadingFrom: inputURL)
        defer { try? inputHandle.close() }
        let process = Process(), output = Pipe()
        process.executableURL = python
        process.arguments = ["-I", "-B", resourceRoot.appendingPathComponent("ghostbar_scrapling.py").path]
        process.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        process.standardInput = inputHandle
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        defer { try? output.fileHandleForReading.close() }
        try running.launch(process)
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + 12)
        timer.setEventHandler { running.terminate() }
        timer.resume()
        defer { timer.cancel() }
        var bytes = Data()
        do {
            while let chunk = try output.fileHandleForReading.read(upToCount: 16_384), !chunk.isEmpty {
                guard bytes.count + chunk.count <= 256 * 1024 else { throw WebSearchError("Scrapling returned too much data.") }
                bytes.append(chunk)
            }
        } catch {
            running.terminate()
            process.waitUntilExit()
            throw error
        }
        process.waitUntilExit()
        try running.checkCancellation()
        guard let result = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
            throw WebSearchError("Scrapling extraction failed or timed out. Please retry.")
        }
        if let error = result["error"] as? String { throw WebSearchError(String(error.prefix(500))) }
        guard process.terminationStatus == 0 else { throw WebSearchError("Scrapling extraction failed. Please retry.") }
        return result
    }
}
