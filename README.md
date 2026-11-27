# Clash Route Watch

Clash Route Watch is a macOS menu bar app that warns when a watched domain uses an unexpected Clash route. It reads active TCP and UDP connections from a local Clash Verge Rev or Mihomo controller and checks that the reported chain contains the proxy groups and nodes you specify.

## Build and run

The app supports macOS 13 and later on Apple silicon and Intel. Building requires Xcode with its macOS SDK and Python 3.

```sh
cp -n config.example.json config.json
./build-app.sh
open "Clash Route Watch.app"
```

Before opening the app, edit `config.json` to set the domains and expected proxy names. The app copies this file on first launch. After that, use **Settings → Import…** or open and edit the app’s copy from Settings.

The menu bar icon shows whether monitoring is healthy, paused, waiting for a snapshot, unable to reach the controller, or seeing a route mismatch. Open the monitor window for active connections and recent events. Settings supports launch at login, spoken warnings, and custom audio files.

## Controller setup

Run Clash with its local controller available. The monitor reads the controller path and authentication settings from Clash Verge Rev’s generated YAML by default. Set `core_config` if your YAML lives elsewhere. Set `socket_path` if your live Unix socket differs from the generated setting. The TCP alternative only accepts loopback addresses.

Each rule uses `exact`, `suffix`, or `keyword` matching. The `require_all` field lists the exact names that must appear in the chain. A connection must have a hostname in the controller snapshot to match a rule. Connections that start and end between polls may go unseen.

## CLI and tests

```sh
python3 route_watch.py --once
python3 -m unittest discover -s . -p 'test_*.py' -v
./native/check.sh
```

The Python CLI takes a single snapshot with `--once` or runs continuously without that flag. See [使用说明.txt](使用说明.txt) for the Chinese usage guide.
