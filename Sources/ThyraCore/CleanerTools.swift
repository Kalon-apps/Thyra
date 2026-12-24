import Foundation

public enum CleanerTools {
    public struct Call: Equatable, Sendable {
        public var program: String, arguments: [String], environment: [String: String]
        public init(program: String, arguments: [String], environment: [String: String]) {
            self.program = program
            self.arguments = arguments
            self.environment = environment
        }
    }
    // Not written yet: nothing is started.
    public static func run(_ call: Call, stop: CleanerStop) -> (ok: Bool, output: String) { (false, "") }
}
