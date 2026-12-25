"""A böngésző nélküli letöltés tesztjei helyi, utánzott Lidl-kiszolgálóval."""
from __future__ import annotations

import contextlib
import io
import json
import re
import threading
import unittest
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from unittest import mock

from test_v320 import HTML, Base


class FakeLidl(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, body="", **headers):
        self.send_response(status)
        for key, value in headers.items():
            self.send_header(key.replace("_", "-"), value)
        data = body.encode()
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        s = self.server.state
        url = urllib.parse.urlsplit(self.path)
        s["log"].append(url.path)
        cookies = dict(c.split("=", 1) for c in (self.headers.get("Cookie") or "").split("; ") if "=" in c)
        if s["errors"]:
            return self.reply(s["errors"].pop(0))
        if url.path == "/mre/purchase-history":
            return self.reply(200, "ok") if cookies.get("authToken") == s["token"] else self.reply(302, Location="/connect/authorize")
        if url.path == "/connect/authorize":
            if s["foreign"]:
                return self.reply(302, Location=f"http://localhost:{self.server.server_port}/steal")
            if cookies.get("sso") != "elo":
                return self.reply(302, Location="/Account/Login")
            s["token"] += "x"
            return self.reply(302, Location="/mre/purchase-history", Set_Cookie=f"authToken={s['token']}; Path=/")
        if url.path in ("/Account/Login", "/steal"):
            return self.reply(200, "<html>belépés</html>")
        if cookies.get("authToken") != s["token"]:
            return self.reply(401)
        tickets = s["tickets"]
        if url.path == "/mre/api/v1/tickets":
            page = int(urllib.parse.parse_qs(url.query)["page"][0])
            if page == s["break_page"]:
                return self.reply(404)
            part = tickets[(page - 1) * 10:page * 10]
            return self.reply(200, json.dumps({"items": part, "size": 10, "totalCount": len(tickets), "page": page}))
        rid = url.path.rsplit("/", 1)[1]
        if rid in s["bad"]:
            return self.reply(404)
        if rid in s["expire_at"]:
            s["expire_at"].remove(rid)
            s["token"] = "mas"
            return self.reply(401)
        return self.reply(200, json.dumps({"ticket": {"id": rid, "htmlPrintedReceipt": HTML}}))


class DirectSyncTests(Base):
    def setUp(self):
        super().setUp()
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), FakeLidl)
        self.server.state = self.state = {
            "token": "t", "errors": [], "foreign": False, "break_page": 0, "bad": set(), "expire_at": set(), "log": [],
            "tickets": [{"id": f"R{i:02d}", "date": f"2026-01-{28 - i:02d}T10:00:00+00:00", "store": "Alfa",
                         "totalAmount": 1010, "articlesCount": 2} for i in range(25)],
        }
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        base = f"http://127.0.0.1:{self.server.server_port}"
        for name in ("BASE_URL", "HOME_URL", "API_LIST", "API_DETAIL"):
            setattr(self.app, name, getattr(self.app, name).replace("https://www.lidl.hu", base))
        self.app.LIDL_HOST = re.compile(r"^127\.0\.0\.1$")
        patcher = mock.patch.object(self.app.time, "sleep")
        self.sleep = patcher.start()
        self.addCleanup(patcher.stop)

    def login(self, sso="elo", token="regi"):
        cookie = lambda n, v: {"name": n, "value": v, "domain": "127.0.0.1", "path": "/", "secure": False, "expires": None}
        self.app.LidlSession("UA", [cookie("sso", sso), cookie("authToken", token)]).save()

    def sync(self, db, full=False):
        with contextlib.redirect_stdout(io.StringIO()) as out:
            self.app.sync_index(db, full)
        return out.getvalue()

    def lists(self):
        return self.state["log"].count("/mre/api/v1/tickets")

    def test_expired_ticket_is_renewed_and_everything_downloaded(self):
        self.login()
        db = self.database()
        self.sync(db)
        self.assertEqual((db.stats()["receipts"], db.stats()["pending"]), (25, 0))
        self.assertEqual(db.savings()["total"], 25 * 1290)
        self.assertEqual(self.app.SESSION_PATH.stat().st_mode & 0o777, 0o600)
        self.assertEqual(self.state["log"].count("/connect/authorize"), 1)
        self.state["log"].clear()
        self.assertIn("Új blokk: 0", self.sync(db))  # a megújított jegy elmentődött, elég az első oldal
        self.assertEqual(self.state["log"], ["/mre/api/v1/tickets"])

    def test_interrupted_list_is_walked_fully_next_time(self):
        self.login()
        db = self.database()
        self.state["break_page"] = 2
        with self.assertRaises(self.app.LidlConnectionError):
            self.sync(db)
        self.state["break_page"] = 0
        self.sync(db)
        self.assertEqual(db.stats()["receipts"], 25)

    def test_ticket_expiring_mid_download_and_bad_receipt(self):
        self.login()
        db = self.database()
        self.state["expire_at"].add("R07")
        self.state["bad"].add("R03")
        self.assertIn("hibás: 1", self.sync(db))
        self.assertEqual((db.stats()["receipts"], db.stats()["pending"]), (24, 1))
        self.state["bad"].clear()
        self.sync(db)
        self.assertEqual(db.stats()["pending"], 0)

    def test_expired_login_asks_for_login_only_with_a_screen(self):
        self.login(sso="lejart")
        db = self.database()
        with mock.patch.object(self.app, "_can_open_window", return_value=False), \
                self.assertRaisesRegex(self.app.LoginNeededError, "--login"):
            self.sync(db)
        self.assertFalse(db.get_meta("last_refresh"))
        with mock.patch.object(self.app, "_can_open_window", return_value=True), \
                mock.patch.object(self.app, "login_in_window", side_effect=self.login) as window:
            self.sync(db)
        window.assert_called_once()
        self.assertEqual(db.stats()["receipts"], 25)

    def test_login_key_opens_window_only_when_needed(self):
        out = io.StringIO()
        with mock.patch.object(self.app, "login_in_window") as window, contextlib.redirect_stdout(out):
            self.login()  # lejárt jegy, de megújítható
            self.app.open_login_page()
            window.assert_not_called()
            self.assertIn("Már be vagy lépve", out.getvalue())
            self.login(sso="lejart")
            self.app.open_login_page()
            window.assert_called_once()
            self.app.logout()
            self.app.open_login_page()
            self.assertEqual(window.call_count, 2)
            self.login()
            self.state["errors"] = [503] * 4
            with self.assertRaises(self.app.LidlConnectionError):
                self.app.open_login_page()
            self.assertEqual(window.call_count, 2)

    def test_missing_and_damaged_session(self):
        for content in (None, "{", "[]", '{"cookies": 3}'):
            if content is not None:
                self.app.SESSION_PATH.write_text(content)
            with self.assertRaises(self.app.LoginNeededError):
                self.app.LidlSession.load()

    def test_temporary_errors_are_retried_and_do_not_log_out(self):
        self.login()
        db = self.database()
        self.state["errors"] = [503, 429]
        self.sync(db)
        self.assertEqual(db.stats()["receipts"], 25)
        self.login()
        before = self.app.SESSION_PATH.read_text()
        self.server.shutdown()
        self.server.server_close()
        with self.assertRaises(self.app.LidlConnectionError) as caught:
            self.sync(db)
        self.assertNotIsInstance(caught.exception, self.app.LoginNeededError)
        self.assertEqual(self.app.SESSION_PATH.read_text(), before)

    def test_never_follows_redirect_to_foreign_host(self):
        self.login()
        self.state["foreign"] = True
        with self.assertRaises(self.app.LidlConnectionError):
            self.sync(self.database())
        self.assertNotIn("/steal", self.state["log"])

    def test_firefox_fallback_still_selectable(self):
        with mock.patch.object(self.app, "USE_FIREFOX", True), \
                mock.patch.object(self.app, "sync_index_firefox") as old:
            self.app.sync_index(None, True)
        old.assert_called_once_with(None, True)


if __name__ == "__main__":
    unittest.main()
