#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
PYTHON_BIN="$(command -v python3)"
SERVICE_LABEL="local.clash-route-watch"
SERVICE_DOMAIN="gui/$(id -u)"
AGENT_FILE="$HOME/Library/LaunchAgents/$SERVICE_LABEL.plist"

"$PYTHON_BIN" - "$PROJECT_DIR" "$PYTHON_BIN" "$AGENT_FILE" <<'PY'
import plistlib
import sys
from pathlib import Path
project, python, target = sys.argv[1:]
p = Path(target)
p.parent.mkdir(parents=True, exist_ok=True)
data = {
    'Label': 'local.clash-route-watch',
    'ProgramArguments': [python, str(Path(project) / 'route_watch.py'), '--config', str(Path(project) / 'config.json')],
    'WorkingDirectory': project,
    'RunAtLoad': True,
    'KeepAlive': True,
    'ThrottleInterval': 10,
    'StandardOutPath': str(Path(project) / 'service.stdout.log'),
    'StandardErrorPath': str(Path(project) / 'service.stderr.log'),
    'ProcessType': 'Background',
}
with p.open('wb') as f:
    plistlib.dump(data, f)
p.chmod(0o644)
PY
plutil -lint "$AGENT_FILE"
launchctl bootout "$SERVICE_DOMAIN/$SERVICE_LABEL" 2>/dev/null || true
# Stop the earlier manually started instance only if the recorded PID still matches.
if [[ -f "$PROJECT_DIR/monitor.pid" ]]; then
    OLD_PID="$(cat "$PROJECT_DIR/monitor.pid")"
    if [[ "$OLD_PID" =~ ^[0-9]+$ ]]; then
        OLD_COMMAND="$(ps -p "$OLD_PID" -o command= 2>/dev/null || true)"
        if [[ "$OLD_COMMAND" == *"python"* && "$OLD_COMMAND" == *"route_watch.py"* ]]; then
            kill "$OLD_PID"
        fi
    fi
fi
launchctl bootstrap "$SERVICE_DOMAIN" "$AGENT_FILE"
launchctl print "$SERVICE_DOMAIN/$SERVICE_LABEL"
echo "Installed: starts at login and restarts automatically. Logs: $PROJECT_DIR/route-watch.log"
