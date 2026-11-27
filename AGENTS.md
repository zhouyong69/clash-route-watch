# Repository Guidelines

## Project Structure & Module Organization

- `route_watch.py` contains the CLI, controller transports, configuration validation, domain matching, route inspection, and macOS notifications.
- `test_route_watch.py` contains the automated unit tests.
- `config.json` defines local monitoring rules; `使用说明.txt` documents setup, configuration, and limitations in Chinese.
- `route-watch.log`, `background.log`, `monitor.pid`, `config.json.bak`, and `__pycache__/` are local runtime or backup artifacts. Keep them out of source changes.

## Build, Test, and Development Commands

Use Python 3.9 or newer. No build step or third-party dependencies are required.

- `python3 -m unittest discover -s . -p 'test_*.py' -v` runs the automated suite without requiring a running Clash instance.
- `python3 route_watch.py --list` lists available proxy and group names from the local controller.
- `python3 route_watch.py --once` checks one snapshot: exit codes are `0` for no observed mismatch, `2` for a mismatch, and `1` for failure.
- `python3 route_watch.py` starts continuous monitoring; stop with Ctrl+C.
- `python3 route_watch.py --test-notification` verifies macOS notification delivery.

Controller commands require Clash Verge Rev with its core running. Use `--config /path/to/config.json` for a separate configuration.

## Coding Style & Naming Conventions

Follow the existing Python style: four-space indentation, `snake_case` functions and variables, `PascalCase` classes, and uppercase constants. Prefer standard-library modules and small functions. No formatter or linter is configured. Preserve Unicode proxy names exactly and update the usage guide when CLI behavior changes.

## Testing Guidelines

Use `unittest`, name files `test_*.py`, and name test methods `test_<behavior>`. Mock controller access and notification subprocesses. Add regression cases for changed matching, validation, transport, or alert behavior. No numeric coverage threshold is configured.

## Commit & Pull Request Guidelines

This directory has no Git metadata, so existing commit conventions cannot be verified. Use concise imperative subjects, such as `Fix suffix matching for trailing dots`. In pull requests, describe the behavior change, link any relevant issue, and report test results. Include notification screenshots only when useful for UI changes.

## Security & Configuration

Keep monitoring read-only. Preserve loopback-only TCP access, disabled environment proxies, and safe notification argument passing. Never log controller secrets or subscription data. Redact domains and node names before sharing logs or configurations.
