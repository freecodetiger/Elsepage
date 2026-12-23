"""Tests that the host verdict rejects false business success."""
import base64
import contextlib
import http.server
import io
import json
import sys
import tempfile
import threading
import unittest
import urllib.error
from pathlib import Path
from unittest.mock import patch

from debug_loop import (decode_screenshot, forward_usb, main, run_save,
                        run_screenshot, wait_ready)


class ScenarioClient:
    def __init__(self, corrupt=False):
        self.corrupt = corrupt
        self.session = 0
        self.saved = False
        self.text = ""

    def request(self, method, path, payload=None):
        if path == "/session":
            self.session += 1
            self.saved = False
            return {"runID": str(self.session)}
        if path == "/snapshot":
            return {"runID": str(self.session),
                    "model": {"state": "saved" if self.saved else "editing", "reflectionID": "r"},
                    "persistence": {"count": int(self.saved), "texts": ["WRONG" if self.corrupt else self.text] if self.saved else [],
                                    "reflectionIDs": ["r"] if self.saved else [], "discussionCount": int(self.saved)}}
        if path == "/actions":
            return self.result
        if path == "/events?after=0":
            return {"events": [{"actionID": "a", "name": n} for n in ["action.started", "reflection.save.returned"]]}
        raise AssertionError(path)

    def action(self, text):
        self.text = text
        self.saved = bool(text.strip())
        self.result = {"status": "completed" if self.saved else "rejected"}
        return "a", self.result


class VerdictTests(unittest.TestCase):
    def test_old_build_reports_upgrade_instead_of_requesting_token(self):
        class OldClient:
            def request(self, *args):
                raise urllib.error.HTTPError("local", 401, "Unauthorized", {}, None)
        with self.assertRaisesRegex(RuntimeError, "old token build"):
            wait_ready(OldClient(), 0, iproxy_log_path=None)

    def test_wait_ready_includes_iproxy_diagnostic_on_connection_error(self):
        class ResetClient:
            def request(self, *args):
                raise ConnectionResetError(54, "Connection reset by peer")
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / "iproxy.log"
            log.write_text("Error connecting to device: Connection refused\n")
            with self.assertRaisesRegex(RuntimeError, "Connection refused"):
                wait_ready(ResetClient(), 0, iproxy_log_path=log)

    @patch("debug_loop.subprocess.Popen")
    @patch("debug_loop.subprocess.check_output", return_value="device-1\n")
    @patch("debug_loop.shutil.which", return_value="tool")
    @patch("debug_loop.socket.create_connection", side_effect=OSError)
    def test_missing_forward_starts_usb_process(self, connection, which, devices, process):
        forward_usb()
        self.assertEqual(process.call_args.args[0], ["iproxy", "-u", "device-1", "18765:18765"])

    @patch("debug_loop.subprocess.Popen")
    @patch("debug_loop.socket.create_connection")
    def test_existing_forward_is_reused(self, connection, process):
        forward_usb()
        process.assert_not_called()

    def test_consistent_three_source_result_passes(self):
        run_save(ScenarioClient(), {})

    def test_ui_success_with_wrong_persistence_fails(self):
        with self.assertRaisesRegex(AssertionError, "Persisted text differs"):
            run_save(ScenarioClient(corrupt=True), {})


class ScreenshotTests(unittest.TestCase):
    def payload(self, raw):
        return {"scale": 2.0, "width": 393.0, "height": 852.0, "bytes": len(raw),
                "png": base64.b64encode(raw).decode()}

    def test_real_png_is_written_to_the_run_directory(self):
        raw = b"\x89PNG\r\n\x1a\n" + b"payload"
        with tempfile.TemporaryDirectory() as directory:
            evidence = run_screenshot(StubClient(self.payload(raw)), Path(directory), 2)
            self.assertEqual(Path(evidence["path"]).read_bytes(), raw)
            self.assertEqual(evidence["bytes"], len(raw))

    def test_http_200_without_a_real_png_fails(self):
        for payload in [{"scale": 2.0}, {"png": "not base64!!"},
                        self.payload(b"not a png at all")]:
            with self.assertRaises(AssertionError):
                decode_screenshot(payload)


class StubClient:
    def __init__(self, payload):
        self.payload = payload
        self.path = None

    def request(self, method, path, payload=None):
        self.path = path
        return self.payload


class CLIEndToEndTests(unittest.TestCase):
    def start_server(self):
        seen = []

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                seen.append(("GET", self.path))
                if self.path == "/status":
                    self._send({"protocolVersion": 1, "actions": ["reflection.submit"]})
                elif self.path.startswith("/events?after="):
                    self._send({"runID": "r1", "lastSequence": 3, "firstSequence": 1, "events": [{"seq": 3}]})
                else:
                    self._send({"error": "unknown_route"}, 404)

            def do_POST(self):
                seen.append(("POST", self.path))
                _ = self.rfile.read(int(self.headers.get("Content-Length", 0)))
                if self.path == "/perf/reset":
                    self._send({"reset": True})
                else:
                    self._send({"error": "unknown_route"}, 404)

            def _send(self, payload, code=200):
                body = json.dumps(payload).encode()
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *args):
                pass

        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        return server, "http://127.0.0.1:%d" % server.server_address[1], seen

    def test_perf_reset_and_events_commands(self):
        server, base, seen = self.start_server()
        try:
            out = io.StringIO()
            with patch.object(sys, "argv", ["debug_loop.py", "perf-reset", "--base", base]), \
                    contextlib.redirect_stdout(out):
                main()
            self.assertEqual(json.loads(out.getvalue()), {"reset": True})

            out = io.StringIO()
            with patch.object(sys, "argv", ["debug_loop.py", "events", "--base", base, "--after", "2"]), \
                    contextlib.redirect_stdout(out):
                main()
            self.assertEqual(json.loads(out.getvalue())["lastSequence"], 3)
            self.assertIn(("POST", "/perf/reset"), seen)
            self.assertIn(("GET", "/events?after=2"), seen)
        finally:
            server.shutdown()
            server.server_close()


if __name__ == "__main__":
    unittest.main()
