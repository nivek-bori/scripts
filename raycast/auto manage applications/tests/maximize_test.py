import ctypes
import os
from pathlib import Path
import sys


LUA_SKIN = "/Applications/Hammerspoon.app/Contents/Frameworks/LuaSkin.framework/Versions/A/LuaSkin"


def main():
    lua = ctypes.CDLL(LUA_SKIN)
    pointer = ctypes.c_void_p

    def bind(name, result, *arguments):
        function = getattr(lua, name)
        function.restype = result
        function.argtypes = arguments
        return function

    new_state = bind("luaL_newstate", pointer)
    open_libs = bind("luaL_openlibs", None, pointer)
    load_file = bind("luaL_loadfilex", ctypes.c_int, pointer, ctypes.c_char_p, ctypes.c_char_p)
    run = bind("lua_pcallk", ctypes.c_int, pointer, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_ssize_t, pointer)
    get_string = bind("lua_tolstring", ctypes.c_char_p, pointer, ctypes.c_int, pointer)
    close = bind("lua_close", None, pointer)

    tests = Path(__file__).resolve().with_suffix(".lua")
    os.chdir(tests.parents[3])
    state = new_state()
    if not state:
        raise RuntimeError("Could not allocate a Lua state")
    try:
        open_libs(state)
        if load_file(state, os.fsencode(tests), None) or run(state, 0, 0, 0, 0, None):
            error = get_string(state, -1, None)
            raise RuntimeError(error.decode(errors="replace") if error else "Unknown Lua error")
    finally:
        close(state)


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError) as error:
        sys.exit(str(error))
