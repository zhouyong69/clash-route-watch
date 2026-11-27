#!/usr/bin/env python3
"""Read-only Clash Verge Rev route monitor. Python 3.9+, no dependencies."""
import argparse
import collections
import datetime
import http.client
import ipaddress
import json
import logging
from logging.handlers import RotatingFileHandler
import os
from pathlib import Path
import socket
import subprocess
import sys
import time
import urllib.request

DEFAULT_CORE = Path.home() / 'Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/clash-verge.yaml'


def scalar(text):
    text = text.strip()
    if text.startswith('"'):
        return json.loads(text)
    if text.startswith("'") and text.endswith("'"):
        return text[1:-1].replace("''", "'")
    return text.split(' #', 1)[0].strip()


def core_settings(path):
    # Read only the three top-level scalar keys; never parse or print subscriptions.
    values = {}
    for line in Path(path).read_text().splitlines():
        if line and not line[0].isspace() and ':' in line:
            key, value = line.split(':', 1)
            if key in ('external-controller', 'external-controller-unix', 'secret'):
                values[key] = scalar(value)
    return values


class UnixHTTP(http.client.HTTPConnection):
    def __init__(self, path):
        super().__init__('localhost', timeout=5)
        self.path = path

    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(self.path)


def fetch(config, endpoint):
    settings = core_settings(config.get('core_config', str(DEFAULT_CORE)))
    unix = config.get('socket_path') or settings.get('external-controller-unix')
    headers = {'Authorization': 'Bearer ' + settings.get('secret', '')}
    if unix:
        conn = UnixHTTP(unix)
        try:
            conn.request('GET', endpoint, headers=headers)
            response = conn.getresponse()
            if response.status != 200:
                raise RuntimeError('controller HTTP ' + str(response.status))
            return json.loads(response.read())
        finally:
            conn.close()
    controller = config.get('controller') or settings.get('external-controller')
    if not controller:
        raise RuntimeError('No controller socket or address found')
    # Do not send the controller secret to a remote host or through environment proxies.
    from urllib.parse import urlsplit
    url = controller if '://' in controller else 'http://' + controller
    parsed = urlsplit(url)
    if parsed.hostname != 'localhost' and not ipaddress.ip_address(parsed.hostname).is_loopback:
        raise ValueError('Only loopback controllers are supported')
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    with opener.open(urllib.request.Request(url.rstrip('/') + endpoint, headers=headers), timeout=5) as response:
        return json.load(response)


def normalize(host):
    return host.lower().rstrip('.').encode('idna').decode('ascii')


def matches(host, rule):
    host = normalize(host)
    value = normalize(rule['value'])
    kind = rule['match']
    if kind == 'exact':
        return host == value
    if kind == 'suffix':
        return host == value or host.endswith('.' + value)
    return value in host


def validate(config):
    for name, default in [('interval_seconds', 3), ('cooldown_seconds', 300)]:
        value = config.get(name, default)
        if not isinstance(value, (int, float)) or isinstance(value, bool) or value <= 0:
            raise ValueError(name + ' must be positive')
    if not config.get('checks'):
        raise ValueError('Configure at least one check')
    for rule in config['checks']:
        if rule.get('match') not in ('exact', 'suffix', 'keyword') or not rule.get('value'):
            raise ValueError('Each check needs match=exact/suffix/keyword and value')
        if not rule.get('require_all') or not all(isinstance(x, str) and x for x in rule['require_all']):
            raise ValueError('Each check needs a non-empty require_all list')
        if not isinstance(rule['require_all'], list):
            raise ValueError('require_all must be a list')


def inspect(connections, checks):
    for conn in connections:
        metadata = conn.get('metadata') or {}
        host = metadata.get('host') or metadata.get('sniffHost')
        if not host:
            continue
        for index, rule in enumerate(checks):
            if matches(host, rule):
                chains = conn.get('chains') or []
                missing = [x for x in rule['require_all'] if x not in chains]
                if missing:
                    yield index, host, chains, missing, conn


def notify(title, message):
    # argv avoids embedding domain/node names in AppleScript source.
    script = 'on run argv\ndisplay notification (item 2 of argv) with title (item 1 of argv)\nend run'
    try:
        result = subprocess.run(['/usr/bin/osascript', '-e', script, title, message],
                                capture_output=True, timeout=8)
        if result.returncode:
            logging.warning('Desktop notification failed; see terminal/log for alerts')
    except (OSError, subprocess.TimeoutExpired):
        logging.warning('Desktop notification unavailable; see terminal/log for alerts')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--config', type=Path, default=Path(__file__).with_name('config.json'))
    parser.add_argument('--once', action='store_true', help='one snapshot; exit 2 on mismatch, 1 on failure')
    parser.add_argument('--list', action='store_true', help='list available proxy/group names')
    parser.add_argument('--test-notification', action='store_true')
    args = parser.parse_args()
    if args.test_notification:
        notify('Clash 分流监控', '测试通知：请检查 macOS 通知设置。')
        return 0
    config = json.loads(args.config.read_text())
    if args.list:
        print('\n'.join(sorted(fetch(config, '/proxies')['proxies'])))
        return 0
    validate(config)
    log_path = args.config.resolve().parent / 'route-watch.log'
    handler = RotatingFileHandler(log_path, maxBytes=1024*1024, backupCount=3, encoding='utf-8')
    logging.basicConfig(level=logging.INFO, format='%(asctime)s %(levelname)s %(message)s',
                        handlers=[handler, logging.StreamHandler()])
    logging.info('Monitor started; %s independent checks; logs: %s', len(config['checks']), log_path)
    recent = collections.OrderedDict()
    last_alert = {}
    failed = False
    last_failure_alert = float('-inf')
    while True:
        now = time.monotonic()
        try:
            snapshot = fetch(config, '/connections')
            conns = snapshot.get('connections') or []
            if failed:
                logging.info('Controller connection recovered')
                if config.get('notifications', True):
                    notify('Clash 分流监控恢复', '已恢复读取连接信息。')
            failed = False
            violations = list(inspect(conns, config['checks']))
            active = {str(c.get('id')) for c in conns}
            # Retain only currently active connection observations; re-evaluate changed chains.
            for key in list(recent):
                if key[0] not in active:
                    del recent[key]
            unknown = sum(not ((c.get('metadata') or {}).get('host') or (c.get('metadata') or {}).get('sniffHost')) for c in conns)
            if args.once:
                logging.info('Snapshot: %d connections, %d without domain, %d mismatches', len(conns), unknown, len(violations))
            for index, host, chains, missing, conn in violations:
                key = (str(conn.get('id')), index, host, tuple(chains))
                alert_key = (index, host, tuple(chains))
                if key not in recent:
                    logging.warning('ROUTE_MISMATCH %s', json.dumps({'host': host, 'expected': config['checks'][index]['require_all'],
                        'actual': chains, 'rule': conn.get('rule'), 'rulePayload': conn.get('rulePayload')}, ensure_ascii=False))
                    recent[key] = True
                if now - last_alert.get(alert_key, float('-inf')) >= config.get('cooldown_seconds', 300):
                    if config.get('notifications', True):
                        notify('Clash 分流异常', f'{host}\n预期包含：{", ".join(missing)}\n实际：{" → ".join(chains) or "未知"}')
                    last_alert[alert_key] = now
            last_alert = {k: v for k, v in last_alert.items() if now-v < config.get('cooldown_seconds', 300)}
            if args.once:
                return 2 if violations else 0
        except (OSError, ValueError, RuntimeError, http.client.HTTPException) as error:
            if not failed or now-last_failure_alert >= config.get('cooldown_seconds', 300):
                logging.error('Controller unavailable: %s', type(error).__name__)
                if config.get('notifications', True):
                    notify('Clash 监控不可用', '无法读取控制接口；当前无法判断分流，请检查 Clash 是否运行。')
                last_failure_alert = now
            failed = True
            if args.once:
                return 1
        time.sleep(config.get('interval_seconds', 3))


if __name__ == '__main__':
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        pass
    except Exception as error:
        print('Error: ' + str(error), file=sys.stderr)
        sys.exit(1)
