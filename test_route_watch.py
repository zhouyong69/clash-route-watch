import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import threading
import socketserver
import http.server

spec = importlib.util.spec_from_file_location('watch', Path(__file__).with_name('route_watch.py'))
w = importlib.util.module_from_spec(spec)
spec.loader.exec_module(w)

class Tests(unittest.TestCase):
    def test_domain_boundaries(self):
        r = {'match': 'suffix', 'value': 'example.com'}
        self.assertTrue(w.matches('API.Example.COM.', r))
        self.assertFalse(w.matches('badexample.com', r))
        self.assertFalse(w.matches('example.com.evil.net', r))

    def test_chain_not_merely_group_presence(self):
        r = {'match': 'suffix', 'value': 'example.com', 'require_all': ['家庭出口', '节点A']}
        c = {'id': '1', 'metadata': {'host': 'api.example.com'}, 'chains': ['节点B', '家庭出口']}
        result = list(w.inspect([c], [r]))
        self.assertEqual(result[0][3], ['节点A'])
        c['chains'] = ['节点A', '家庭出口']
        self.assertEqual(list(w.inspect([c], [r])), [])
        c['chains'] = ['DIRECT']
        self.assertEqual(len(list(w.inspect([c], [r]))), 1)

    def test_unknown_host_not_inferred_from_ip(self):
        self.assertEqual(list(w.inspect([{'metadata': {'destinationIP': '1.2.3.4'}}], [])), [])

    def test_unix_transport_and_config_reload(self):
        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.end_headers()
                self.wfile.write(b'{"connections": []}')
            def log_message(self, *args): pass
        with tempfile.TemporaryDirectory() as tmp:
            sock = str(Path(tmp)/'api.sock')
            core = Path(tmp)/'core.yaml'
            core.write_text(f"external-controller-unix: '{sock}'\nsecret: 'not-logged'\n")
            with patch.object(w.socket, 'socket') as socket_mock:
                connection = w.UnixHTTP(sock)
                connection.connect()
                socket_mock.return_value.connect.assert_called_once_with(sock)
                socket_mock.return_value.settimeout.assert_called_once_with(5)
            with patch.object(w, 'UnixHTTP') as transport:
                response = transport.return_value.getresponse.return_value
                response.status = 200
                response.read.return_value = b'{"connections": []}'
                self.assertEqual(w.fetch({'core_config': str(core)}, '/connections'), {'connections': []})
                transport.return_value.close.assert_called_once()
            core.write_text("external-controller: '127.0.0.1:1'\n")
            self.assertNotIn('external-controller-unix', w.core_settings(core))

    def test_notification_does_not_interpolate_source(self):
        payload = 'example" & do shell script "danger'
        with patch.object(w.subprocess, 'run') as run:
            run.return_value.returncode = 0
            w.notify('title', payload)
            args = run.call_args.args[0]
            self.assertNotIn(payload, args[2])
            self.assertEqual(args[-1], payload)

if __name__ == '__main__': unittest.main()
