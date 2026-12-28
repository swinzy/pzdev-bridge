#!/bin/bash
# Runs the tests in the game's own Lua engine. Needs a JDK as new as the game's Java (25).
# run.sh GAME: the folder with stdlib.lua, and projectzomboid.jar in it or in java/
set -e
game=$(realpath "${1:?give the folder of the game or of the dedicated server}")
here=$(dirname "$(realpath "$0")")
jar=$game/projectzomboid.jar; [ -f "$jar" ] || jar=$game/java/projectzomboid.jar
cd "$game" # the Lua engine reads stdlib.lua from the current folder
exec "${JAVA:-java}" -cp "$jar" "$here/LuaRunner.java" "$here/bridge_test.lua" "$here/../mod/pzdev-bridge/42/media/lua/shared"
