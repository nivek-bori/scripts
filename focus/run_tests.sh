#!/bin/sh
# Run the Lua test suites with fake Hammerspoon services. Nothing here touches the real blocker.
#   sh run_tests.sh                              every folder
#   sh run_tests.sh trigger                      only trigger/tests
#   sh run_tests.sh action_remove_distraction    only that action's tests
set -eu

cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"

temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/focus-proof-tests.XXXXXX")
trap 'rm -rf "$temp_dir"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
export FOCUS_MEDIA_TEST_DIR="$temp_dir"

lua_runner=
for candidate in lua lua5.5 lua5.4 lua55 lua54; do
  if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -e '
    local major, minor = _VERSION:match("(%d+)%.(%d+)")
    major, minor = tonumber(major), tonumber(minor)
    os.exit(major > 5 or (major == 5 and minor >= 4))
  ' >/dev/null 2>&1; then
    lua_runner=$candidate
    break
  fi
done

if [ -z "$lua_runner" ]; then
  frameworks="${HAMMERSPOON_APP:-/Applications/Hammerspoon.app}/Contents/Frameworks"
  headers="$frameworks/LuaSkin.framework/Headers"
  if [ ! -f "$headers/lua.h" ] || ! command -v clang >/dev/null 2>&1; then
    echo 'Tests require Lua 5.4+ or Hammerspoon with LuaSkin headers and clang.' >&2
    exit 1
  fi

  lua_runner="$temp_dir/lua"
  clang -I "$headers" -F "$frameworks" -framework LuaSkin \
    -Wl,-rpath,"$frameworks" -x c - -o "$lua_runner" <<'C'
#include <stdio.h>
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>

#if LUA_VERSION_NUM < 504
#error Focus proof tests require Lua 5.4 or later
#endif

int main(int argc, char **argv) {
    if (argc != 2) return 1;

    lua_State *lua = luaL_newstate();
    if (!lua) {
        fputs("Could not initialize Lua.\n", stderr);
        return 1;
    }

    luaL_openlibs(lua);
    int failed = luaL_dofile(lua, argv[1]) != LUA_OK;
    if (failed) {
        const char *message = lua_tostring(lua, -1);
        fprintf(stderr, "%s\n", message ? message : "Lua raised a non-string error.");
    }
    lua_close(lua);
    return failed;
}
C
fi

if [ "$#" -eq 0 ]; then set -- trigger action_*; fi

status=0
for folder in "$@"; do
  folder=${folder%/}
  if [ ! -d "$folder/tests" ]; then
    echo "No tests folder in $folder" >&2
    status=1
    continue
  fi
  for test in "$folder"/tests/*.lua; do
    [ -e "$test" ] || continue
    case "$(basename "$test")" in
      console.lua|live_*.lua) continue ;;   # run inside Hammerspoon, not here
    esac
    printf 'Running %s\n' "$test"
    "$lua_runner" "$test" || status=1
  done
done
exit "$status"
