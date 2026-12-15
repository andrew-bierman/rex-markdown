#!/bin/sh
# Stand-in renderer for the Rex smoke tests. Installed under a renderer's binary name (for example
# as `glow`), it answers the version probe, then prints how it was invoked and what the file holds,
# so a captured pane proves the command rex-markdown built and shows a reload.
name=$(basename "$0")
case "$1" in
  --version | -V | --help) echo "fake $name 0.0"; exit 0 ;;
esac
for arg in "$@"; do file=$arg; done
# Record the exact arguments before watchexec can clear the screen again.
if [ "$file" = "$HOME/.cache/rex-markdown/smoke/sample.md" ]; then
  printf '%s\0' "$name" "$@" > "$HOME/.cache/rex-markdown/renderer.argv"
fi
echo "FAKE-RENDERER name=$name argv=$*"
echo "FAKE-RENDERER lines=$(wc -l < "$file") last=$(tail -n 1 "$file")"
