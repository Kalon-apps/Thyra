import Testing
@testable import ThyraCore

@Suite struct ProcessListsTests {
    @Test func processesKeepNamesAndSortByCPU() {
        let output = """
               42  10.2  16000 Wed Dec  9 18:43:00 2026     /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
                1   0.1   2048 Mon Dec  7 19:00:46 2026     /sbin/launchd
               31 240.0  12288 Wed Dec  9 18:43:01 2026     python3
               10  10.2   4096 Wed Dec  9 18:43:02 2026     /bin/zsh
               30   NaN   4096 Wed Dec  9 18:43:03 2026     /bin/zsh
               12   0.1
            """
        let rows = ProcessLists.processes(output)
        #expect(rows.map(\.pid) == [31, 10, 42, 1])
        #expect(rows.map(\.name) == ["python3", "zsh", "Google Chrome", "launchd"])
        #expect(rows.first?.cpu == 240)
        #expect(rows.first?.residentKiB == 12288)
        #expect(rows.first?.identity == "Wed Dec  9 18:43:01 2026     python3")
        #expect(rows.filter { $0.matches("CHROME") }.map(\.pid) == [42])
        #expect(rows.filter { $0.matches("31") }.map(\.name) == ["python3"])
    }

    @Test func portsKeepLocalListenersAndCollapseDuplicates() {
        let output = [
            "p42\0cDev Server\0", "f8\0PTCP\0n127.0.0.1:3000\0", "f9\0PTCP\0n[::1]:3000\0",
            "f10\0PUDP\0n*:3000\0", "f11\0PUDP\0n*:13000\0",
            "f12\0PUDP\0n*:*\0", "f13\0PUDP\0n127.0.0.1:3001->127.0.0.1:4000\0",
            "f14\0PUDP\0n*:65536\0", "f15\0PTCP\0n*:0\0",
            "p11\0cOther Server\0", "f5\0PTCP\0n*:3000\0", "f6\0PUDP\0n[fe80::1%en0]:53\0",
            "p12\0", "f4\0PUDP\0n*:123\0",
        ].joined(separator: "\n")
        let rows = ProcessLists.listeningPorts(output)
        #expect(rows.map(\.port) == [53, 3000, 3000, 3000, 13000])
        #expect(rows.map(\.pid) == [11, 11, 42, 42, 42])
        #expect(rows.map(\.transport) == [.udp, .tcp, .tcp, .udp, .udp])
        #expect(rows.filter { $0.matches("3000") }.count == 3)
        #expect(rows.filter { $0.matches("dev server") }.count == 3)
        #expect(ProcessLists.listeningPorts("").isEmpty)
    }

    @Test func invalidOwnersAndMetricsDoNotDiscardValidRows() {
        let identity = "Wed Dec  9 18:43:02 2026     /bin/Café [1]"
        let raw = ["0 1 1", "-1 1 1", "2147483648 1 1", "1 inf 1", "2 1 9223372036854775808", "3 1 0"]
            .map { "\($0) \(identity)" }.joined(separator: "\n")
        let rows = ProcessLists.processes(raw)
        #expect(rows.map(\.pid) == [3])
        #expect(ProcessLists.filtered(rows, query: "CAFÉ [").map(\.pid) == [3])
        #expect(ProcessLists.filtered(rows, query: ".*").isEmpty)
    }

    @Test func portsResetOwnerAndMatchNumericQueriesExactly() {
        let raw = ["p1\0cServer 80\0", "f1\0PTCP\0n*:8080\0", "p0\0cbad\0", "f1\0PTCP\0n*:80\0",
                   "p2147483648\0cbad\0", "f2\0PTCP\0n*:80\0"].joined(separator: "\n")
        let rows = ProcessLists.listeningPorts(raw)
        #expect(rows.map(\.pid) == [1])
        #expect(ProcessLists.filtered(rows, query: "80").isEmpty)
        #expect(ProcessLists.filtered(rows, query: "TcP") == rows)
    }

    @Test func macOSListsHaveRefreshAndSymbolDefaults() throws {
        let defaults = Config.standard
        #expect(defaults.macosRefresh == 2)
        #expect(defaults.commandSymbols["macos:procs"] == "waveform.path.ecg")
        #expect(defaults.commandSymbols["macos:ports"] == "network")
        #expect(try Config.parse("[macos]\nrefresh = 5.5").macosRefresh == 5.5)
        #expect(throws: ConfigError.self) { try Config.parse("[macos]\nrefresh = 0") }
    }
}
