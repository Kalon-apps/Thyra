import Foundation

/// Memory that is free again goes back to macOS at once instead of being kept in case it is needed soon.
/// Many of macOS's own helpers run like this. It is read from the environment before the first line of a program.
enum SpareMemory {
    static let word = "MallocSpaceEfficient"

    /// A long-lived process started without the word re-execs itself once in place with the word set,
    /// then removes the word from its environment so user scripts and launched tools never inherit it.
    static func giveBack() {
        if getenv(word) != nil {
            unsetenv(word)
        } else if let program = Bundle.main.executablePath {
            setenv(word, "1", 1)
            execv(program, CommandLine.unsafeArgv)
            unsetenv(word)
        }
    }
}
