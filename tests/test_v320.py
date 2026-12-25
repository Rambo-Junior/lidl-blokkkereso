"""Offline regressziós tesztek a 3.2.0 javításaihoz és új funkcióihoz."""
from __future__ import annotations

import csv
import datetime as dt
import importlib.util
import os
from pathlib import Path
import sqlite3
import tempfile
import unittest

from test_v310 import ROOT, load_app

HTML = (
    '<pre>\r\n<span>Fejléc</span>\r\n'
    '<span id="1" class="article" data-art-id="7" data-art-quantity="2" data-unit-price="1000,00" '
    'data-art-description="SAJT">  2,000 db * 1&nbsp;000,00 Ft /db </span>\r\n'
    '<span id="2" class="article" data-art-id="7" data-art-quantity="2" data-unit-price="1000,00" '
    'data-art-description="SAJT">SAJT                2&nbsp;000  C00</span>\r\n'
    '<span id="3" class="discount" data-promotion-id="x">LIDL PLUS KEDVEZM&Eacute;NY    -1&nbsp;200 eC00</span>\r\n'
    '<span id="4" class="article" data-art-id="8" data-unit-price="300,00" '
    'data-art-description="KENY&Eacute;R 20%">KENY&Eacute;R 20%             300  C00</span>\r\n'
    '<span id="5" class="discount" data-promotion-id="y">KEDVEZM&Eacute;NY 30%    -90 eC00</span>\r\n'
    '</pre>'
)


class Base(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        old = os.environ.get("XDG_DATA_HOME")
        os.environ["XDG_DATA_HOME"] = tmp.name
        try:
            self.app = load_app()
            spec = importlib.util.spec_from_file_location("host320", ROOT / "native/lidl-native-host.py")
            self.host = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(self.host)
        finally:
            if old is None:
                os.environ.pop("XDG_DATA_HOME", None)
            else:
                os.environ["XDG_DATA_HOME"] = old

    def database(self):
        db = self.app.Database()
        self.addCleanup(db.close)
        return db

    def add(self, db, rid="r1", date="2026-11-15T11:30:34+00:00", store="Győr Árvíztűrő u. 1", html=HTML, total=1010):
        db.save_detail({"id": rid, "date": date, "store": store, "totalAmount": total},
                       {"ticket": {"htmlPrintedReceipt": html}})


class InterruptedListTests(Base):
    def page(self, run, page, total=3, mode="incremental"):
        items = [{"id": f"R{(total - page) * 10 + i:02d}", "date": "2026-01-01", "store": "x"} for i in range(10)]
        return self.host.handle({"action": "list_page", "runId": run, "mode": mode, "page": page,
                                 "totalPages": total, "totalCount": total * 10, "items": items})["continueList"]

    def done(self, run):
        return self.host.handle({"action": "list_done", "runId": run, "reachedLastPage": True})["pending"]

    def test_interrupted_walk_is_resumed_then_fast_again(self):
        self.assertTrue(self.page("a", 1))  # itt szakad meg
        self.assertEqual([self.page("b", n) for n in (1, 2, 3)], [True, True, False])
        self.assertEqual(len(self.done("b")), 30)
        self.assertFalse(self.page("c", 1))  # teljes bejárás után ismét gyors

    def test_index_from_older_version_gets_one_full_walk(self):
        for n in (1, 2, 3):
            self.page("a", n, mode="full")
        self.done("a")
        with self.host.db_connect() as c:
            c.execute("DELETE FROM meta")
        self.assertTrue(self.page("b", 1))

    def test_interrupted_resume_is_resumed_again(self):
        self.page("a", 1)
        self.page("b", 1)
        self.assertTrue(self.page("c", 1))


class SearchTests(Base):
    def test_accented_store_date_formats_and_wildcards(self):
        db = self.database()
        self.add(db)
        for query in ("Győr", "ÁRVÍZTŰRŐ", "gyor sajt", "2026.11.15.", "2026.11.15", "2026. 11. 15.",
                      "2026-11-15", "2026.11", "2026/11/15 sajt"):
            self.assertTrue(db.search(query), query)
        for query in ("2026.11.16", "2026.1", "%%", "_"):
            self.assertFalse(db.search(query), query)
        self.assertEqual(len(db.search("20%")), 1)

    def test_filters_combine(self):
        db = self.database()
        F = self.app.SearchFilter
        today = dt.datetime.now().astimezone().date()
        self.add(db, "new", today.isoformat() + "T10:00:00+00:00", "Alfa")
        self.add(db, "old", "2023-05-01T10:00:00+00:00", "Béta")
        self.assertEqual(db.search_count("sajt"), 2)
        self.assertEqual([r["receipt_id"] for r in db.search("sajt", filters=F(months=1))], ["new"])
        self.assertEqual([r["receipt_id"] for r in db.search("sajt", filters=F(year="2023"))], ["old"])
        self.assertEqual(db.search("sajt", filters=F(year="2023", store="Alfa")), [])
        self.assertEqual(db.years()[-1], "2023")
        self.assertEqual(db.search_count("sajt", F(store="Béta")), 1)

    def test_months_ago_clamps_month_end(self):
        ago = self.app.months_ago
        self.assertEqual(ago(dt.date(2026, 3, 31), 1), dt.date(2026, 2, 28))
        self.assertEqual(ago(dt.date(2026, 1, 15), 3), dt.date(2025, 10, 15))
        self.assertEqual(ago(dt.date(2028, 2, 29), 12), dt.date(2027, 2, 28))


class DiscountTests(Base):
    def test_discounts_belong_to_preceding_item(self):
        db = self.database()
        self.add(db)
        self.assertEqual(db.savings(), {"plus": 1200.0, "other": 90.0, "total": 1290.0})
        spend = {r["description"]: r["spend"] for r in db.top_products()}
        self.assertEqual(spend, {"SAJT": 800.0, "KENYÉR 20%": 210.0})
        self.assertEqual(sum(spend.values()), 1010)
        self.add(db)  # újraindexelés nem duplázhat
        self.assertEqual(db.savings()["total"], 1290.0)

    def test_old_index_is_backfilled_once(self):
        db = self.database()
        self.add(db)
        with db.connection:
            db.connection.execute("DROP TABLE discounts")
            db.connection.execute("DELETE FROM meta")
        self.assertEqual(self.database().savings()["total"], 1290.0)

    def test_price_history_uses_paid_unit_price(self):
        db = self.database()
        self.add(db, "a", "2026-01-01T10:00:00+00:00", html=HTML.split('<span id="3"')[0] + "</pre>")
        self.add(db, "b", "2026-02-01T10:00:00+00:00")
        rows = db.price_history("7", "sajt")
        self.assertEqual([r["shelf"] for r in rows], [1000, 1000])
        self.assertEqual([r["paid"] for r in rows], [1000, 400])
        self.assertIn("legolcsóbb: 400 Ft", self.app.price_summary(rows))

    def test_same_period_month_change(self):
        db = self.database()
        today = dt.datetime.now().astimezone().date()
        previous = self.app.months_ago(today, 1)
        self.add(db, "now", today.isoformat() + "T01:00:00+00:00", total=1500)
        self.add(db, "prev", previous.isoformat() + "T10:00:00+00:00", total=1000)
        later = previous + dt.timedelta(days=1)
        if later.month == previous.month:
            self.add(db, "later", later.isoformat() + "T10:00:00+00:00", total=9000)
        self.assertAlmostEqual(db.stats()["month_change_pct"], 50.0)


class ParserTests(Base):
    LINE = '<span class="article" data-art-id="{}" data-art-quantity="{}" data-unit-price="{}" data-art-description="{}">{}</span>\n'

    def html(self):
        return "<pre>" + "".join([
            self.LINE.format("9", "1", "399,00", "CIDER", "CIDER     399  C00"),
            self.LINE.format("9", "-1", "-399,00", "CIDER", "CIDER    -399 sC00"),
            self.LINE.format("5", "1", "1799,00", '"MILBONA" GOUDA SA', "&quot;MILBONA&quot; GOUDA SA   1&nbsp;799  B00"),
        ]) + ('<span id="purchase_summary_1">R&Eacute;SZ&Ouml;SSZEG:   1&nbsp;799 Ft </span>\n'
              '<span id="purchase_summary_2">NY KUPON BEVALTAS     -501 eC00</span>\n'
              '<span id="purchase_summary_3">TELJES KEDVEZM&Eacute;NY    501 Ft</span></pre>')

    def test_storno_quoted_name_and_receipt_coupon(self):
        db = self.database()
        self.add(db, html=self.html(), total=1298)
        spend = {r["description"]: r["spend"] for r in db.top_products()}
        self.assertEqual(spend, {"CIDER": 0.0, '"MILBONA" GOUDA SA': 1799.0})
        self.assertEqual(db.search_count("milbona gouda"), 1)
        self.assertEqual(db.savings()["other"], 501.0)
        self.assertEqual([r["paid"] for r in db.price_history("9", "cider")], [399.0])

    def test_old_index_items_are_repaired_without_touching_good_rows(self):
        db = self.database()
        self.add(db)
        self.add(db, "r2", html=self.html())
        with db.connection:
            db.connection.execute("DELETE FROM meta")
            db.connection.execute("UPDATE items SET item_total=NULL WHERE item_total<0")
            db.connection.execute("DELETE FROM items WHERE article_id='5'")
        ids = "SELECT id FROM items WHERE receipt_id='r1' ORDER BY id"
        before = [tuple(r) for r in db.connection.execute(ids)]
        again = self.database()
        self.assertEqual([tuple(r) for r in again.connection.execute(ids)], before)
        self.assertEqual(again.search_count("milbona"), 1)
        self.assertEqual(again.connection.execute("SELECT MIN(item_total) FROM items").fetchone()[0], -399)


class DepositTests(Base):
    def test_deposits_are_not_top_products_but_stay_searchable(self):
        db = self.database()
        names = ("Visszav.díj BF 1db", "Visszav. díj BF 4db", "Visszav.díj BF, 12db", "TEJ")
        body = "".join(ParserTests.LINE.format(i, 1, "50,00", n, f"{n}     50  E00") for i, n in enumerate(names, 1))
        self.add(db, html=f"<pre>{body}</pre>", total=200)
        self.assertEqual([r["description"] for r in db.top_products()], ["TEJ"])
        self.assertEqual(db.search_count("visszav"), 3)
        self.assertEqual(db.stats()["spend_total"], 200)


class ViewAndExportTests(Base):
    def test_highlight_points_to_searched_line(self):
        lines, marked = self.app.receipt_view_lines(HTML, 2)
        self.assertEqual(lines, self.app.receipt_plain_text(HTML).splitlines())
        text = [lines[i] for i in sorted(marked)]
        self.assertEqual(len(text), 2)
        self.assertTrue(text[0].startswith("SAJT"))
        self.assertTrue(text[1].startswith("LIDL PLUS"))

    def test_backup_restore_roundtrip_and_rejections(self):
        db = self.database()
        self.add(db)
        backup = db.backup()
        self.assertEqual(backup.stat().st_mode & 0o777, 0o600)
        db.clear_index()
        safety = db.restore(backup)
        self.assertTrue(safety.exists())
        self.assertEqual(db.stats()["receipts"], 1)
        self.assertEqual(db.savings()["total"], 1290.0)
        with self.assertRaises(ValueError):
            db.backup(backup)
        bad = self.dir / "bad.sqlite3"
        bad.write_bytes(b"nem adatbazis" * 100)
        foreign = self.dir / "android.db"
        with sqlite3.connect(foreign) as c:
            c.execute("CREATE TABLE receipts(id TEXT, total TEXT)")
        cut = self.dir / "cut.sqlite3"
        cut.write_bytes(backup.read_bytes()[:9000])
        for path in (bad, foreign, cut, self.dir / "nincs", db.path):
            with self.assertRaises(ValueError, msg=str(path)):
                db.restore(path)
            self.assertEqual(db.stats()["receipts"], 1)

    def test_csv(self):
        db = self.database()
        self.add(db)
        path, count = db.export_csv()
        self.assertEqual(count, 2)
        with path.open(encoding="utf-8-sig", newline="") as handle:
            rows = list(csv.DictReader(handle, delimiter=";"))
        self.assertEqual((rows[0]["Termék"], rows[0]["Összeg"], rows[0]["Kedvezmény"], rows[0]["Fizetett"]),
                         ("SAJT", "2000", "1200", "800"))


if __name__ == "__main__":
    unittest.main()
