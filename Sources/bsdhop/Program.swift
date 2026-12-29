import Foundation

/// Other programs that bsdhop runs and waits for.
enum Program {
    /// Returns the exit code, or nil if the program did not start.
    static func run(
        _ path: String, _ arguments: [String], input: FileHandle = .nullDevice, in directory: String? = nil
    ) -> Int32? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = input
        if let directory { process.currentDirectoryURL = URL(fileURLWithPath: directory) }
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        return process.terminationReason == .exit ? process.terminationStatus : 128 + process.terminationStatus
    }

    /// Runs another command of bsdhop itself.
    static func bsdhop(
        _ arguments: [String], input: FileHandle = .nullDevice, in directory: String? = nil
    ) -> Int32? {
        run(Bundle.main.executablePath ?? "", arguments, input: input, in: directory)
    }
}
