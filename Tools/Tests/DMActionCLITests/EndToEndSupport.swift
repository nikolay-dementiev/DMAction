import Foundation
import XCTest
import os

/// What the built `dmaction` printed and how it ended.
struct ProcessRun {
    let status: Int32
    let out: String
    let err: String
    let killedByGuard: Bool

    /// The one JSON object that `--json` printed on standard output.
    func document(file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        XCTAssertTrue(out.hasSuffix("\n"), "the document ends its line", file: file, line: line)
        XCTAssertEqual(out.filter { $0 == "\n" }.count, 1, "standard output is one line", file: file, line: line)
        let object = try JSONSerialization.jsonObject(with: Data(out.utf8))
        return try XCTUnwrap(object as? [String: Any], "one JSON object", file: file, line: line)
    }

    /// The `result` object of the envelope.
    func result(file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        try XCTUnwrap(try document(file: file, line: line)["result"] as? [String: Any],
            "the result object", file: file, line: line)
    }
}

/// Runs the built binary in a fresh folder with a clean environment, the pattern of DMDevKit's own end-to-end tests.
enum EndToEnd {
    /// A run that is not over by then is killed and fails its test: a hang is a failure, not a wait.
    static let guardSeconds = 30.0

    /// The binary that `swift test` builds next to the test bundle.
    static func binary() throws -> URL {
        let bundle = Bundle(for: MarkerClass.self).bundleURL
        let candidate = bundle.deletingLastPathComponent().appendingPathComponent("dmaction")
        guard FileManager.default.isExecutableFile(atPath: candidate.path) else {
            throw MissingBinary(path: candidate.path)
        }
        return candidate
    }

    /// `closedOutput` starts the binary through `sh` with standard output closed (`>&-`), as a caller can.
    static func run(
        _ arguments: [String], closedOutput: Bool = false, file: StaticString = #filePath, line: UInt = #line
    ) throws -> ProcessRun {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dmaction-e2e-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let outURL = folder.appendingPathComponent("out")
        let errURL = folder.appendingPathComponent("err")
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        let process = Process()
        if closedOutput {
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "exec \"$0\" \"$@\" >&-", try binary().path] + arguments
        } else {
            process.executableURL = try binary()
            process.arguments = arguments
        }
        process.currentDirectoryURL = folder
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": folder.path, "NO_COLOR": "1"]
        process.standardOutput = try FileHandle(forWritingTo: outURL)
        process.standardError = try FileHandle(forWritingTo: errURL)
        process.standardInput = FileHandle.nullDevice
        let killed = KillFlag()
        let guardItem = DispatchWorkItem {
            killed.set()
            process.terminate()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + guardSeconds, execute: guardItem)
        try process.run()
        process.waitUntilExit()
        guardItem.cancel()
        let out = try XCTUnwrap(String(bytes: try Data(contentsOf: outURL), encoding: .utf8), "standard output is UTF-8")
        let err = try XCTUnwrap(String(bytes: try Data(contentsOf: errURL), encoding: .utf8), "standard error is UTF-8")
        XCTAssertFalse(killed.value, "the run ended by itself, not by the guard", file: file, line: line)
        return ProcessRun(status: process.terminationStatus, out: out, err: err, killedByGuard: killed.value)
    }

    private final class MarkerClass {}

    /// The binary is not where `swift test` puts it. A test that cannot run is a failure, not a skip.
    struct MissingBinary: Error { let path: String }
}

private final class KillFlag: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)
    func set() { state.withLock { $0 = true } }
    var value: Bool { state.withLock { $0 } }
}
