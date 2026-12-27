import Foundation

/// Only metadata is parsed during discovery. Keep the source with the command so
/// an open confirmation can never authorize a different file after an edit.
public struct LuaCommands: Sendable {
    public private(set) var scripts: [String: ScriptCommand] = [:]
    public private(set) var errors: [String] = []

    struct Module: Equatable, Sendable {
        let file: URL
        let source: Data
    }

    public init(configURL: URL) {
        let root = configURL.deletingLastPathComponent()
        let directory = root.appendingPathComponent("commands")
        let plugins = root.appendingPathComponent("plugins")
        var files: [(URL, String?)] = []
        do {
            let commands = try FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)
            files = commands.filter { $0.pathExtension == "lua" }.map { ($0, nil) }
        } catch CocoaError.fileReadNoSuchFile { }
        catch { errors.append(error.localizedDescription) }

        // Only replace an existing, enabled command. Never execute a config module
        // in the embedded VM, including during startup or a background scan.
        if FileManager.default.fileExists(atPath: plugins.path) {
            for id in LuaPlugin.ids {
                let file = plugins.appendingPathComponent(id.replacingOccurrences(of: ":", with: "/") + ".lua")
                if FileManager.default.fileExists(atPath: file.path) { files.append((file, id)) }
            }
        }
        for (file, overrideID) in files.sorted(by: { $0.0.path < $1.0.path }) {
            do {
                guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
                let data = try Data(contentsOf: file)
                guard let source = String(data: data, encoding: .utf8) else { throw ConfigError("expected UTF-8") }
                var fields: [String: TOMLValue] = [:]
                let marker = "--[[thyra"
                if source.hasPrefix(marker) {
                    let rest = source.dropFirst(marker.count)
                    guard let end = rest.range(of: "]]") else { throw ConfigError("missing closing ]]") }
                    fields = try TOMLParser.parse(String(rest[..<end.lowerBound]))
                }
                guard fields["run"] == nil else { throw ConfigError("the Lua file supplies run") }
                let id = file.deletingPathExtension().lastPathComponent
                if let overrideID, fields["name"] == nil { fields["name"] = .string(overrideID) }
                fields["run"] = .string(file.path)
                if fields["output"] == nil { fields["output"] = .string("show") }
                var script = try ScriptCommand.parse(.table([id: .table(fields)]))[id]!
                script.lua = Module(file: file, source: data)
                scripts[overrideID ?? ("lua:" + id)] = script
            } catch { errors.append("\(file.lastPathComponent): \(error)") }
        }
    }

    /// Compile without running any command or loading its dependencies.
    public func validate() throws {
        var problems = errors
        for (id, script) in scripts.sorted(by: { $0.key < $1.key }) {
            if case .failure(let error) = ScriptRunner.execute(script, query: "", shell: "/bin/sh",
                    home: FileManager.default.homeDirectoryForCurrentUser, checkLua: true) {
                problems.append("\(id): \(error.message) \(error.stderr)")
            }
        }
        if !problems.isEmpty { throw ConfigError(problems.joined(separator: "\n")) }
    }

    static var interpreter: String? {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/lua").path
        return ["/opt/homebrew/bin/lua", "/usr/local/bin/lua", "/opt/local/bin/lua", bundled]
            .first(where: FileManager.default.isExecutableFile)
    }

    static let bootstrap = #"""
    local path = os.getenv("THYRA_LUA_FILE")
    local dir = path:match("^(.*)/")
    package.path = dir .. "/?.lua;" .. dir .. "/?/init.lua;" .. package.path
    thyra = { query = os.getenv("THYRA_QUERY"), directory = dir }
    -- Quote each argument as one literal shell word, including embedded newlines.
    local function word(s)
        assert(type(s) == "string" and not s:find("%z"), "expected a string without NUL")
        return "'" .. s:gsub("'", "'\\''") .. "'"
    end
    function thyra.exec(argv)
        assert(type(argv) == "table" and #argv > 0, "expected a command and arguments")
        local words = {}
        for i, arg in ipairs(argv) do words[i] = word(arg) end
        local stream = assert(io.popen(table.concat(words, " "), "r"))
        local text = stream:read("a")
        local ok, reason, code = stream:close()
        if not ok then return nil, reason .. " " .. code, text end
        return text
    end
    function thyra.open(target)
        return thyra.exec({"/usr/bin/open", "--", target})
    end
    thyra.clipboard = {
        read = function() return thyra.exec({"/usr/bin/pbpaste"}) end,
        write = function(text)
            local stream = assert(io.popen("/usr/bin/pbcopy", "w"))
            assert(stream:write(text))
            return stream:close()
        end
    }
    local run = assert(load(io.read("*a"), "@" .. path, "t", _ENV))
    if os.getenv("THYRA_CHECK") == "1" then return end
    local result = run(thyra)
    if type(result) == "table" and os.getenv("THYRA_ITEMS") == "1" then
        local function quote(s)
            assert(type(s) == "string", "item fields must be strings")
            return '"' .. s:gsub('[%c"\\]', function(c)
                return string.format("\\u%04x", string.byte(c))
            end) .. '"'
        end
        local rows = {}
        for i, item in ipairs(result) do
            local fields = {}
            for _, key in ipairs({"title", "label", "detail", "url", "symbol"}) do
                if item[key] then fields[#fields+1] = quote(key) .. ":" .. quote(item[key]) end
            end
            if item.actions then
                local actions = {}
                for j, action in ipairs(item.actions) do
                    local parts = {}
                    for _, key in ipairs({"title", "url", "copy"}) do
                        if action[key] then parts[#parts+1] = quote(key) .. ":" .. quote(action[key]) end
                    end
                    if action.run then
                        local argv = {}
                        for k, arg in ipairs(action.run) do argv[k] = quote(arg) end
                        parts[#parts+1] = '"run":[' .. table.concat(argv, ",") .. "]"
                    end
                    actions[j] = "{" .. table.concat(parts, ",") .. "}"
                end
                fields[#fields+1] = '"actions":[' .. table.concat(actions, ",") .. "]"
            end
            rows[i] = "{" .. table.concat(fields, ",") .. "}"
        end
        result = "[" .. table.concat(rows, ",") .. "]"
    end
    if type(result) == "table" then result = table.concat(result, "\n") end
    if result ~= nil then io.write(result) end
    """#
}
