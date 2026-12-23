import Foundation
import ThyraLua

/// Trusted modules shipped with Thyra. User commands always run out of process.
/// Each call owns its VM, including when two background scans overlap.
public enum LuaPlugin {
    public static let ids = [
        "bluetooth:devices", "brew:install", "brew:uninstall", "brew:upgrade", "clipboard:typewrite",
        "downloads:show_last", "downloads:show_last_media", "herdr:agents", "macos:caffeinate",
        "macos:empty_trash", "macos:ports", "macos:procs", "macos:restart", "macos:shut_down",
        "macos:sleep", "pdf:open", "rex:agents", "spotify:play_pause", "steam:games",
        "taildrop:send", "wifi:join", "words:synonym_search"
    ]

    private static let directory: URL = {
        if Bundle.main.bundleURL.pathExtension == "app" {
            return Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/plugins")
        }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("plugins")
    }()

    private static let idSet = Set(ids)

    private static func source(for id: String) throws -> Data {
        guard idSet.contains(id) else { throw ConfigError("Unknown Lua plugin \(id)") }
        let path = id.replacingOccurrences(of: ":", with: "/") + ".lua"
        return try Data(contentsOf: directory.appendingPathComponent(path))
    }

    public static func validate() throws {
        for id in ids { _ = try Module(id) }
    }

    public static func call<T: Decodable>(_ id: String, _ method: String, _ input: Any, as: T.Type) throws -> T {
        do {
            let module = try Module(id)
            let value = try module.call(method, input)
            if let result = value as? T { return result }
            let data = try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            let problem = ConfigError("\(id).\(method): \(error)")
            NSLog("thyra: %@", problem.description)
            throw problem
        }
    }

    private final class Module {
        let vm: OpaquePointer
        deinit { lua_close(vm) }

        init(_ id: String) throws {
            let data = try LuaPlugin.source(for: id)
            guard let state = thyra_lua_new() else { throw ConfigError("Cannot create Lua state") }
            vm = state
            let status = data.withUnsafeBytes {
                luaL_loadbufferx(state, $0.bindMemory(to: CChar.self).baseAddress, $0.count, "@\(id)", "t")
            }
            guard status == LUA_OK, lua_pcallk(state, 0, 1, 0, 0, nil) == LUA_OK else {
                throw ConfigError(try string(-1))
            }
            guard lua_type(state, -1) == LUA_TTABLE else { throw ConfigError("\(id) must return a table") }
        }

        func call(_ method: String, _ input: Any) throws -> Any {
            guard lua_getfield(vm, -1, method) == LUA_TFUNCTION else { throw ConfigError("Missing function") }
            try push(input)
            guard lua_pcallk(vm, 1, 1, 0, 0, nil) == LUA_OK else { throw ConfigError(try string(-1)) }
            return try read(depth: 0)
        }

        private func push(_ value: Any) throws {
            guard lua_checkstack(vm, 4) != 0 else { throw ConfigError("Lua stack full") }
            switch value {
            case let text as String:
                text.withCString { _ = lua_pushlstring(vm, $0, text.utf8.count) }
            case let number as NSNumber:
                if CFGetTypeID(number) == CFBooleanGetTypeID() {
                    lua_pushboolean(vm, number.boolValue ? 1 : 0)
                } else if number.doubleValue == Double(number.int64Value) {
                    lua_pushinteger(vm, number.int64Value)
                } else {
                    lua_pushnumber(vm, number.doubleValue)
                }
            case let array as [Any]:
                lua_createtable(vm, Int32(array.count), 0)
                for (i, element) in array.enumerated() {
                    try push(element)
                    lua_rawseti(vm, -2, Int64(i + 1))
                }
            case let object as [String: Any]:
                lua_createtable(vm, 0, Int32(object.count))
                for (key, element) in object {
                    try push(key)
                    try push(element)
                    lua_rawset(vm, -3)
                }
            case is NSNull: lua_pushnil(vm)
            default: throw ConfigError("Unsupported Lua argument \(type(of: value))")
            }
        }

        private func string(_ index: Int32) throws -> String {
            var count = 0
            guard let bytes = lua_tolstring(vm, index, &count),
                  let text = String(bytes: UnsafeRawBufferPointer(start: bytes, count: count), encoding: .utf8)
            else { throw ConfigError("Invalid Lua string") }
            return text
        }

        private func read(depth: Int) throws -> Any {
            guard depth < 32, lua_checkstack(vm, 3) != 0 else { throw ConfigError("Lua result too deeply nested") }
            switch lua_type(vm, -1) {
            case LUA_TNIL: return NSNull()
            case LUA_TBOOLEAN: return lua_toboolean(vm, -1) != 0
            case LUA_TSTRING: return try string(-1)
            case LUA_TNUMBER:
                if lua_isinteger(vm, -1) != 0 { return lua_tointegerx(vm, -1, nil) }
                return lua_tonumberx(vm, -1, nil)
            case LUA_TTABLE:
                var object = [String: Any]()
                var array = [Any]()
                let count = Int(lua_rawlen(vm, -1))
                lua_pushnil(vm)
                while lua_next(vm, -2) != 0 {
                    if lua_type(vm, -2) == LUA_TSTRING {
                        object[try string(-2)] = try read(depth: depth + 1)
                    } else {
                        // Read indexed fields in sequence below. lua_next does not promise key order.
                        let index = lua_tointegerx(vm, -2, nil)
                        guard lua_isinteger(vm, -2) != 0, index > 0, index <= count else {
                            throw ConfigError("Invalid Lua result key")
                        }
                    }
                    lua_settop(vm, -2)
                }
                if !object.isEmpty {
                    guard count == 0 else { throw ConfigError("Mixed Lua table") }
                    return object
                }
                for i in 0..<count {
                    lua_rawgeti(vm, -1, Int64(i + 1))
                    array.append(try read(depth: depth + 1))
                    lua_settop(vm, -2)
                }
                return array
            default: throw ConfigError("Unsupported Lua result")
            }
        }
    }
}
