#!/bin/sh
# Walks through what Tuckle shows, in under a minute.
L="${TUCKLE:-$HOME/.local/bin/tuckle}"
unset __CFBundleIdentifier # otherwise nothing opens while this terminal is in front
echo "Watch the notch at the top of your screen."
for p in 0.1 0.3 0.5 0.7 0.9; do
  "$L" push --id demo-deploy --title "Demo: deploying" --state running --progress "$p" || exit 1
  sleep 1.5
done
echo "1. A deploy finishes: the notch opens with a green tick"
"$L" push --id demo-deploy --title "Demo: deployed" --detail "Finished" --state success --ttl 20
sleep 7
echo "2. Tests fail: it opens with a red error"
"$L" push --id demo-test --title "Demo: tests failed" --detail "exit 1" --state error
sleep 7
echo "3. Claude asks for permission: click either button (this is a sample, nothing runs)"
answer=$(mktemp)
echo '{"session_id":"demo","cwd":"/sample/project","hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"echo this is only a demo","description":"Sample request, nothing will run"}}' | "$L" hook > "$answer" &
hook=$!
waited=0
while kill -0 $hook 2>/dev/null && [ $waited -lt 20 ]; do sleep 1; waited=$((waited + 1)); done
kill $hook 2>/dev/null; wait $hook 2>/dev/null
case "$(cat "$answer")" in
  *'"allow"'*) echo "   You clicked Allow Once" ;;
  *'"deny"'*) echo "   You clicked Deny" ;;
  *) echo "   No click, so Claude's own prompt would decide" ;;
esac
rm -f "$answer"
"$L" clear claude-demo
"$L" clear demo-deploy; "$L" clear demo-test
echo "Done."
