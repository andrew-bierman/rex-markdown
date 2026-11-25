#!/usr/bin/env bash
# rex config check on a scratch init that loads rex-markdown from this checkout.
# The scratch file lives under ~/.cache/rex-markdown; your own init.lua is never read or written.
set -eu
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DIR="$HOME/.cache/rex-markdown/check"
mkdir -p "$DIR"
cat > "$DIR/init.lua" <<LUA
package.path = "$REPO/lua/?.lua;$REPO/lua/?/init.lua;" .. package.path
require("rex-markdown").setup{}
LUA
rex config check "$DIR/init.lua"
