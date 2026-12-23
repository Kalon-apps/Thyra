// Build the pinned upstream amalgamation without its command-line entry point.
#define MAKE_LIB
#define LUA_USE_POSIX
#include "../../Vendor/Lua/onelua.c"

lua_State *thyra_lua_new(void) {
    lua_State *L = luaL_newstate();
    if (!L) return NULL;
    const luaL_Reg libraries[] = {
        {"_G", luaopen_base}, {"table", luaopen_table}, {"string", luaopen_string},
        {"math", luaopen_math}, {"utf8", luaopen_utf8}, {NULL, NULL}
    };
    for (const luaL_Reg *lib = libraries; lib->name; ++lib) {
        luaL_requiref(L, lib->name, lib->func, 1);
        lua_pop(L, 1);
    }
    const char *excluded[] = {"dofile", "loadfile", "load", "print", "warn", NULL};
    for (int i = 0; excluded[i]; ++i) {
        lua_pushnil(L);
        lua_setglobal(L, excluded[i]);
    }
    return L;
}
