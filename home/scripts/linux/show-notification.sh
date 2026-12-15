#!/bin/bash

# Show missed notifications: mako history + still active ones.
# Oldest first, newest at bottom.

fmt='reverse | .[] | "\u001b[1;33m[\(.app_name // "?")]\u001b[0m \u001b[1m\(.summary // "")\u001b[0m\n    \(.body // "" | gsub("\n"; "\n    "))"'

echo "== history =="
makoctl history -j | jq -r "$fmt"

echo
echo "== active =="
makoctl list -j | jq -r "$fmt"

# Pop history back on screen (hidden while do-not-disturb is on).
n=$(makoctl history -j | jq length)
for _ in $(seq "$n"); do
  makoctl restore
done
