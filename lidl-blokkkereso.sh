#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -Eeuo pipefail

# V4.0.0: belépés saját WebKit-ablakban, letöltés közvetlenül a terminálból, böngésző nélkül.
# A v3-as Firefox-kiegészítős út tartalékként megmaradt: --firefox vagy LIDL_TRANSPORT=firefox.

APP_ID="lidl-blokkkereso"
APP_NAME="Lidl blokk- és termékkereső"
APP_VERSION="4.0.1"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/${APP_ID}"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/${APP_ID}"
PY_APP="$CACHE_DIR/lidl_app.py"
INSTALL_PATH="$HOME/.local/bin/lidl-blokkkereso-v3"
DESKTOP_FILE="$HOME/.local/share/applications/lidl-blokkkereso-v3.desktop"

mkdir -p "$DATA_DIR" "$CACHE_DIR"

err() {
  printf '\nHIBA: %s\n' "$*" >&2
  exit 1
}

info() {
  printf '%s\n' "$*"
}

install_desktop() {
  mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications"
  cp -- "$0" "$INSTALL_PATH"
  chmod +x "$INSTALL_PATH"
  cat > "$DESKTOP_FILE" <<EOF
[Desktop Entry]
Type=Application
Name=$APP_NAME
Comment=Nem hivatalos helyi kereső a Lidl digitális nyugtáihoz
Exec=$INSTALL_PATH
Icon=utilities-terminal
Terminal=true
Categories=Utility;Office;
StartupNotify=true
EOF
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true
  fi
  info "Telepítve: $INSTALL_PATH"
  info "Az alkalmazásmenüben keresd: $APP_NAME"
  exit 0
}

uninstall_desktop() {
  rm -f -- "$INSTALL_PATH" "$DESKTOP_FILE"
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true
  fi
  info "Az indító eltávolítva. A helyi adatbázis megmaradt itt: $DATA_DIR"
  exit 0
}

case "${1:-}" in
  --install) install_desktop ;;
  --uninstall) uninstall_desktop ;;
  --version)
    printf '%s %s\n' "$APP_NAME" "$APP_VERSION"
    exit 0
    ;;
  --about)
    cat <<'EOF'
Lidl blokk- és termékkereső – nem hivatalos közösségi eszköz.
Nem áll kapcsolatban a Lidl-lel, és a Lidl nem támogatja vagy hagyta jóvá.
A belépés a Lidl saját oldalán történik, egy külön ablakban; a letöltés közvetlen.
Nem tárol Lidl-jelszót; a belépés sütijeit csak a felhasználó által olvasható fájlban őrzi.
A helyi blokkindex a felhasználó saját profiljában marad.
Licenc: MIT
EOF
    exit 0
    ;;
  --license)
    cat <<'EOF'
MIT License

Copyright (c) 2026 Lidl blokk- és termékkereső contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
EOF
    exit 0
    ;;
esac

command -v python3 >/dev/null 2>&1 || err "A python3 nincs telepítve. Ubuntu/Debian: sudo apt install python3"

# A Python-rész mindig újraírásra kerül, így a .sh frissítése automatikusan frissíti az alkalmazást is.
awk '/^__LIDL_PYTHON_APP_BEGIN__$/ {found=1; next} /^__LIDL_PYTHON_APP_END__$/ {found=0} found {print}' "$0" > "$PY_APP"
chmod 600 "$PY_APP"

# Szándékosan lecseréljük a shell folyamatot a Python alkalmazásra.
# shellcheck disable=SC2093
exec python3 "$PY_APP" "$@"

# A következő heredoc az awk által kinyert beágyazott Python alkalmazás.
# Shell szempontból szándékosan nem végrehajtható.
# shellcheck disable=SC2317
: <<'__LIDL_PYTHON_PAYLOAD__'
__LIDL_PYTHON_APP_BEGIN__
from __future__ import annotations

import argparse
import calendar
import csv
import curses
import datetime as dt
import html
import http.client
import json
import locale
import os
import re
import secrets
import shutil
import subprocess
import sqlite3
import sys
import textwrap
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
import webbrowser
from html.parser import HTMLParser
from http.cookiejar import Cookie, CookieJar
from pathlib import Path
from typing import Any, Iterable, NamedTuple


APP_NAME = "Lidl blokk- és termékkereső"
APP_VERSION = "4.0.1"
BASE_URL = "https://www.lidl.hu"
LOGIN_URL = (
    BASE_URL
    + "/mla/?country_code=hu&language=hu-HU&client_id=HungaryRetailClient"
)
HOME_URL = (
    BASE_URL
    + "/mre/purchase-history?client_id=HungaryRetailClient"
      "&country_code=hu&language=hu-HU&page=1"
)
API_LIST = BASE_URL + "/mre/api/v1/tickets?country=HU&page={page}"
API_DETAIL = BASE_URL + "/mre/api/v1/tickets/{receipt_id}?country=HU&languageCode=hu-HU"
DETAIL_URL = BASE_URL + "/mre/purchase-detail?t={receipt_id}"

DATA_DIR = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share")) / "lidl-blokkkereso"
DB_PATH = DATA_DIR / "lidl_receipts.sqlite3"
BACKUP_DIR = DATA_DIR / "backups"
EXPORT_DIR = DATA_DIR / "exports"
SEARCH_LIMIT = 300
PARSER_VERSION = "3.2.0"
SESSION_PATH = DATA_DIR / "session.json"
# A belépés és a letöltés kizárólag ezekkel a kiszolgálókkal beszélhet.
LIDL_HOST = re.compile(r"(^|\.)lidl\.(hu|com)$")
USE_FIREFOX = os.environ.get("LIDL_TRANSPORT", "").lower() == "firefox"
V3_RUNS_DIR = DATA_DIR / "v3-runs"
V3_HOST_NAME = "hu.lidl.blokkkereso"
V3_EXTENSION_ID = "lidl-blokkkereso-v3@rambo-junior"
V3_HOST_MANIFEST = Path.home() / ".mozilla/native-messaging-hosts" / f"{V3_HOST_NAME}.json"
V3_HOST_HELPER = Path.home() / ".local/lib/lidl-blokkkereso-v3/lidl-native-host.py"
V3_SYNC_TIMEOUT_SECONDS = int(os.environ.get("LIDL_V3_SYNC_TIMEOUT", "600"))
V3_PROBE_TIMEOUT_SECONDS = int(os.environ.get("LIDL_V3_PROBE_TIMEOUT", "30"))
V3_KEEP_RUNS = os.environ.get("LIDL_V3_KEEP_RUNS", "0") == "1"
V3_STARTUP_RETRIES = max(0, int(os.environ.get("LIDL_V3_STARTUP_RETRIES", "1")))

DATA_DIR.mkdir(parents=True, exist_ok=True)
V3_RUNS_DIR.mkdir(parents=True, exist_ok=True)

try:
    locale.setlocale(locale.LC_ALL, "")
except locale.Error:
    pass



def normalize(value: Any) -> str:
    text = str(value or "")
    decomposed = unicodedata.normalize("NFD", text)
    return "".join(ch for ch in decomposed if unicodedata.category(ch) != "Mn").lower().strip()


def parse_number(value: Any) -> float | None:
    if value is None or value == "":
        return None
    cleaned = str(value).replace("\xa0", "").replace(" ", "").replace(",", ".")
    cleaned = re.sub(r"[^0-9.\-]", "", cleaned)
    if not cleaned:
        return None
    try:
        return float(cleaned)
    except ValueError:
        return None


def money(value: Any) -> str:
    try:
        number = float(value)
    except (TypeError, ValueError):
        return "–"
    if number.is_integer():
        return f"{int(number):,}".replace(",", " ") + " Ft"
    return f"{number:,.2f}".replace(",", "X").replace(".", ",").replace("X", " ") + " Ft"


def pretty_date(value: str | None) -> str:
    if not value:
        return "–"
    try:
        parsed = dt.datetime.fromisoformat(value.replace("Z", "+00:00"))
        return parsed.astimezone().strftime("%Y.%m.%d. %H:%M")
    except ValueError:
        return value


def months_ago(day: dt.date, months: int) -> dt.date:
    """Naptári hónapokkal korábbi nap; hónap végén a rövidebb hónap utolsó napjára igazít."""
    year, month0 = divmod(day.year * 12 + day.month - 1 - months, 12)
    last = calendar.monthrange(year, month0 + 1)[1]
    return dt.date(year, month0 + 1, min(day.day, last))


def search_tokens(query: str) -> list[str]:
    """Keresőszavak; a 2026.11.15. és a 2026. 11. 15. alakot az adatbázis ISO dátumára írja át."""
    def iso(match: re.Match[str]) -> str:
        parts = [match.group(1)] + [f"{int(g):02d}" for g in match.groups()[1:] if g]
        return " " + "-".join(parts) + " "

    query = re.sub(
        r"(?<![\d.\-/])((?:19|20)\d{2})[.\-/]\s*(\d{1,2})(?:[.\-/]\s*(\d{1,2}))?(?!\d)\.?", iso, query
    )
    return [token for token in (normalize(part) for part in query.split()) if token]


class SearchFilter(NamedTuple):
    months: int = 0
    year: str = ""
    store: str = ""

    def active(self) -> bool:
        return bool(self.months or self.year or self.store)

    def describe(self) -> str:
        parts = []
        if self.months:
            parts.append(f"utolsó {self.months} hónap")
        elif self.year:
            parts.append(self.year)
        if self.store:
            parts.append(self.store)
        return " · ".join(parts) or "nincs"


class ArticleParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.current: dict[str, str] | None = None
        self.current_text: list[str] = []
        self.articles: list[tuple[int, dict[str, str], str]] = []
        self.line_no = 0
        # (a megelőző terméksor száma, felirat + összeg)
        self.discounts: list[tuple[int, str]] = []
        self.in_discount = False
        self.discount_line = 0

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if tag.lower() != "span":
            return
        attr = {k: (v or "") for k, v in attrs}
        classes = set(attr.get("class", "").split())
        if "article" in classes and "data-art-description" in attr:
            self.current = attr
            self.current_text = []
            self.line_no += 1
        elif "discount" in classes or attr.get("id", "").startswith("purchase_summary_"):
            # Az összesítőben levont kupon az egész blokkra szól: 0. sor.
            self.in_discount = True
            self.discount_line = self.line_no if "discount" in classes else 0
            self.current_text = []

    def handle_data(self, data: str) -> None:
        if self.current is not None or self.in_discount:
            self.current_text.append(data)

    def handle_endtag(self, tag: str) -> None:
        if tag.lower() == "span" and self.current is not None:
            text = "".join(self.current_text).strip()
            self.articles.append((self.line_no, self.current, text))
            self.current = None
            self.current_text = []
        elif tag.lower() == "span" and self.in_discount:
            self.discounts.append((self.discount_line, "".join(self.current_text).strip()))
            self.in_discount = False
            self.current_text = []


class PreParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.in_pre = False
        self.parts: list[str] = []
        self.article_no = 0
        # terméksor száma -> a hozzá tartozó szövegsorok (a kedvezménysorral együtt)
        self.article_rows: dict[int, list[int]] = {}

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if tag.lower() == "pre":
            self.in_pre = True
        elif tag.lower() == "span":
            attr = {k: (v or "") for k, v in attrs}
            classes = set(attr.get("class", "").split())
            is_article = "article" in classes and "data-art-description" in attr
            if is_article:
                self.article_no += 1
            if is_article or "discount" in classes:
                row = "".join(self.parts).count("\n")
                self.article_rows.setdefault(self.article_no, []).append(row)

    def handle_endtag(self, tag: str) -> None:
        if tag.lower() == "pre":
            self.in_pre = False

    def handle_data(self, data: str) -> None:
        if self.in_pre:
            self.parts.append(data)


def parse_items(receipt_html: str) -> list[dict[str, Any]]:
    parser = ArticleParser()
    parser.feed(receipt_html or "")
    items: list[dict[str, Any]] = []
    for line_no, attrs, text in parser.articles:
        # A mennyiség × egységár sor külön span, utána jön a tényleges terméksor.
        if re.search(r"Ft\s*/\s*(db|kg)\b", text, re.IGNORECASE):
            continue
        description = attrs.get("data-art-description", "").strip()
        if not description or any('"' in name for name in attrs):
            # A Lidl nem védi az idézőjelet az attribútumban ("MILBONA" GOUDA): a látható sorból olvassuk.
            description = re.sub(r"\s+-?\d[\d\xa0]*\s+[a-z]?[A-E]\d{2}\s*$", "", text, flags=re.IGNORECASE).strip()
        if not description:
            continue
        # A blokk ezreselválasztója NBSP; a normál szóköz az oszlopok közti kitöltés.
        # Így csak a sor legutolsó száma lesz a tételösszeg, a terméknévben lévő cikkszám nem.
        # Az "s" előtag sztornót vagy üvegvisszaváltást jelöl (-399 sC00).
        total_match = re.search(r"(-?\d(?:[\d\xa0]*\d)?)\s+[a-z]?[A-E]\d{2}\s*$", text, re.IGNORECASE)
        items.append(
            {
                "line_no": line_no,
                "article_id": attrs.get("data-art-id", ""),
                "description": description,
                "normalized": normalize(description),
                "quantity": parse_number(attrs.get("data-art-quantity")) or 1.0,
                "unit_price": parse_number(attrs.get("data-unit-price")),
                "item_total": parse_number(total_match.group(1)) if total_match else None,
                "tax_type": attrs.get("data-tax-type", ""),
            }
        )
    return items


def parse_discounts(receipt_html: str) -> list[dict[str, Any]]:
    """Kedvezménysorok; mindegyik az előtte álló terméksorhoz tartozik."""
    parser = ArticleParser()
    parser.feed(receipt_html or "")
    result: list[dict[str, Any]] = []
    for line_no, text in parser.discounts:
        match = re.search(r"^(.*?)\s+-\s*(\d(?:[\d\xa0]*\d)?)\s+[a-z]?[A-E]\d{2}\s*$", text, re.IGNORECASE | re.DOTALL)
        amount = parse_number(match.group(2)) if match else None
        if match and amount:
            label = " ".join(match.group(1).split()) or "KEDVEZMÉNY"
            result.append({"line_no": line_no, "label": label, "amount": amount})
    return result


def receipt_view_lines(receipt_html: str, line_no: int | None = None) -> tuple[list[str], set[int]]:
    """A blokk szövegsorai és a kiemelendő tétel sorindexei."""
    parser = PreParser()
    parser.feed(receipt_html or "")
    raw = html.unescape("".join(parser.parts)).replace("\xa0", " ").split("\n")
    skipped = 0
    while skipped < len(raw) and not raw[skipped].strip():
        skipped += 1
    lines = receipt_plain_text(receipt_html).splitlines()
    rows = parser.article_rows.get(line_no, []) if line_no is not None else []
    return lines, {row - skipped for row in rows if 0 <= row - skipped < len(lines)}


def receipt_plain_text(receipt_html: str) -> str:
    parser = PreParser()
    parser.feed(receipt_html or "")
    text = html.unescape("".join(parser.parts)).replace("\xa0", " ")
    lines = [line.rstrip() for line in text.splitlines()]
    while lines and not lines[0].strip():
        lines.pop(0)
    while lines and not lines[-1].strip():
        lines.pop()
    return "\n".join(lines)


def receipt_total_from_html(receipt_html: str) -> float | None:
    """A blokk végösszegének kinyerése a nyomtatott nyugtából.

    A Lidl lista/detail API egyes blokkoknál 0 vagy hiányzó totalAmount értéket ad,
    miközben a htmlPrintedReceipt tartalmazza a valós fizetendő összeget.
    """
    text = receipt_plain_text(receipt_html)
    patterns = (
        r"(?im)^\s*ÖSSZESEN:\s*(-?\d[\d ]*(?:,\d{1,2})?)\s*Ft\s*$",
        r"(?im)^\s*fizetendő\s+(-?\d[\d ]*(?:,\d{1,2})?)\s*Ft\s*$",
    )
    for pattern in patterns:
        match = re.search(pattern, text)
        if match:
            return parse_number(match.group(1))
    return None


class Database:
    def __init__(self, path: Path = DB_PATH) -> None:
        self.path = path
        self.connection = sqlite3.connect(path)
        self.connection.row_factory = sqlite3.Row
        # Vásárlási adatok: más helyi felhasználó ne olvashassa.
        path.chmod(0o600)
        self.connection.create_function("lbk_norm", 1, normalize, deterministic=True)
        self.connection.execute("PRAGMA foreign_keys=ON")
        self.connection.execute("PRAGMA journal_mode=WAL")
        self.connection.execute("PRAGMA synchronous=NORMAL")
        self._prepare()

    def _prepare(self) -> None:
        self._create_schema()
        self._repair_receipt_summaries()
        self._reparse_saved_receipts()

    def _create_schema(self) -> None:
        self.connection.executescript(
            """
            CREATE TABLE IF NOT EXISTS meta (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS receipts (
                id TEXT PRIMARY KEY,
                receipt_date TEXT,
                total_amount REAL,
                articles_count INTEGER,
                store TEXT,
                receipt_html TEXT,
                indexed_ok INTEGER NOT NULL DEFAULT 0,
                indexed_at TEXT
            );

            CREATE TABLE IF NOT EXISTS items (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                receipt_id TEXT NOT NULL,
                line_no INTEGER NOT NULL,
                article_id TEXT,
                description TEXT NOT NULL,
                normalized TEXT NOT NULL,
                quantity REAL,
                unit_price REAL,
                item_total REAL,
                tax_type TEXT,
                receipt_date TEXT,
                store TEXT,
                UNIQUE(receipt_id, line_no),
                FOREIGN KEY(receipt_id) REFERENCES receipts(id) ON DELETE CASCADE
            );

            CREATE TABLE IF NOT EXISTS discounts (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                receipt_id TEXT NOT NULL,
                line_no INTEGER NOT NULL,
                label TEXT NOT NULL,
                amount REAL NOT NULL,
                FOREIGN KEY(receipt_id) REFERENCES receipts(id) ON DELETE CASCADE
            );

            CREATE INDEX IF NOT EXISTS idx_discounts_line ON discounts(receipt_id, line_no);
            CREATE INDEX IF NOT EXISTS idx_items_normalized ON items(normalized);
            CREATE INDEX IF NOT EXISTS idx_items_article ON items(article_id);
            CREATE INDEX IF NOT EXISTS idx_items_receipt ON items(receipt_id);
            CREATE INDEX IF NOT EXISTS idx_receipts_date ON receipts(receipt_date DESC);
            """
        )
        self.connection.commit()

    def _repair_receipt_summaries(self) -> None:
        """Megjavítja a régebben 0/hiányzó összeggel vagy tételszámmal mentett blokkokat.

        Nem kér le semmit a Lidltől: kizárólag a már helyben tárolt receipt_html alapján dolgozik.
        """
        rows = self.connection.execute(
            """
            SELECT id, total_amount, articles_count, receipt_html
            FROM receipts
            WHERE indexed_ok=1
              AND receipt_html IS NOT NULL AND receipt_html <> ''
              AND (total_amount IS NULL OR total_amount <= 0
                   OR articles_count IS NULL OR articles_count <= 0)
            """
        ).fetchall()
        if not rows:
            return
        with self.connection:
            for row in rows:
                receipt_html = row["receipt_html"] or ""
                total = row["total_amount"]
                count = row["articles_count"]
                if total is None or float(total or 0) <= 0:
                    parsed_total = receipt_total_from_html(receipt_html)
                    if parsed_total is not None:
                        total = parsed_total
                if count is None or int(count or 0) <= 0:
                    parsed_count = len(parse_items(receipt_html))
                    if parsed_count > 0:
                        count = parsed_count
                self.connection.execute(
                    "UPDATE receipts SET total_amount=?, articles_count=? WHERE id=?",
                    (total, count, row["id"]),
                )

    ITEM_FIELDS = (
        "line_no", "article_id", "description", "normalized", "quantity", "unit_price", "item_total", "tax_type"
    )

    def _reparse_saved_receipts(self) -> None:
        """A 3.2.0 előtt mentett blokkokat egyszer újraolvassa a helyi HTML-ből, hálózat nélkül."""
        if self.get_meta("parser_version") == PARSER_VERSION:
            return
        rows = self.connection.execute(
            "SELECT id, receipt_html, receipt_date, store FROM receipts WHERE indexed_ok=1 AND receipt_html <> ''"
        ).fetchall()
        with self.connection:
            self.connection.execute("DELETE FROM discounts")
            for row in rows:
                self._insert_discounts(row["id"], row["receipt_html"])
                items = parse_items(row["receipt_html"])
                saved = self.connection.execute(
                    f"SELECT {','.join(self.ITEM_FIELDS)} FROM items WHERE receipt_id=? ORDER BY line_no", (row["id"],)
                ).fetchall()
                if items and [tuple(old) for old in saved] != [tuple(i[f] for f in self.ITEM_FIELDS) for i in items]:
                    self.connection.execute("DELETE FROM items WHERE receipt_id=?", (row["id"],))
                    self._insert_items(row["id"], items, row["receipt_date"], row["store"])
            self.connection.execute(
                "INSERT INTO meta(key,value) VALUES('parser_version',?) "
                "ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                (PARSER_VERSION,),
            )

    def _insert_items(
        self, receipt_id: str, items: list[dict[str, Any]], receipt_date: str, store: str
    ) -> None:
        self.connection.executemany(
            f"INSERT INTO items(receipt_id,receipt_date,store,{','.join(self.ITEM_FIELDS)}) "
            "VALUES(?,?,?,?,?,?,?,?,?,?,?)",
            [(receipt_id, receipt_date, store, *(item[f] for f in self.ITEM_FIELDS)) for item in items],
        )

    def _insert_discounts(self, receipt_id: str, receipt_html: str) -> None:
        self.connection.executemany(
            "INSERT INTO discounts(receipt_id,line_no,label,amount) VALUES(?,?,?,?)",
            [(receipt_id, d["line_no"], d["label"], d["amount"]) for d in parse_discounts(receipt_html)],
        )

    def close(self) -> None:
        self.connection.close()

    def get_meta(self, key: str, default: str = "") -> str:
        row = self.connection.execute("SELECT value FROM meta WHERE key=?", (key,)).fetchone()
        return row[0] if row else default

    def set_meta(self, key: str, value: Any) -> None:
        self.connection.execute(
            "INSERT INTO meta(key,value) VALUES(?,?) "
            "ON CONFLICT(key) DO UPDATE SET value=excluded.value",
            (key, str(value)),
        )
        self.connection.commit()

    def upsert_metadata(self, tickets: Iterable[dict[str, Any]]) -> list[str]:
        new_ids: list[str] = []
        for ticket in tickets:
            receipt_id = str(ticket.get("id", ""))
            if not receipt_id:
                continue
            exists = self.connection.execute("SELECT 1 FROM receipts WHERE id=?", (receipt_id,)).fetchone()
            if not exists:
                new_ids.append(receipt_id)
            self.connection.execute(
                """
                INSERT INTO receipts(id, receipt_date, total_amount, articles_count, store, indexed_ok)
                VALUES(?,?,?,?,?,0)
                ON CONFLICT(id) DO UPDATE SET
                    receipt_date=excluded.receipt_date,
                    total_amount=CASE
                        WHEN excluded.total_amount IS NOT NULL AND excluded.total_amount > 0
                        THEN excluded.total_amount ELSE receipts.total_amount END,
                    articles_count=CASE
                        WHEN excluded.articles_count IS NOT NULL AND excluded.articles_count > 0
                        THEN excluded.articles_count ELSE receipts.articles_count END,
                    store=excluded.store
                """,
                (
                    receipt_id,
                    ticket.get("date"),
                    ticket.get("totalAmount"),
                    ticket.get("articlesCount"),
                    ticket.get("store") or "",
                ),
            )
        self.connection.commit()
        return new_ids

    def all_receipt_ids(self) -> set[str]:
        return {row[0] for row in self.connection.execute("SELECT id FROM receipts")}

    def pending_rows(self) -> list[sqlite3.Row]:
        return self.connection.execute(
            "SELECT id, receipt_date, total_amount, articles_count, store "
            "FROM receipts WHERE indexed_ok=0 ORDER BY receipt_date DESC"
        ).fetchall()

    def save_detail(self, ticket: dict[str, Any], detail: dict[str, Any]) -> int:
        receipt = detail.get("ticket") or {}
        receipt_id = str(ticket.get("id") or receipt.get("id") or "")
        if not receipt_id:
            raise ValueError("Hiányzó blokkazonosító")
        receipt_html = receipt.get("htmlPrintedReceipt") or ""
        if not receipt_html:
            raise ValueError("A blokknak nincs HTML-tartalma")
        receipt_date = ticket.get("date") or receipt.get("date") or ""
        store = ticket.get("store") or ((receipt.get("store") or {}).get("name")) or ""
        items = parse_items(receipt_html)
        detail_total = ticket.get("totalAmount") or receipt.get("totalAmount") or receipt_total_from_html(receipt_html)
        detail_count = ticket.get("articlesCount") or receipt.get("articlesCount") or len(items)

        with self.connection:
            self.connection.execute("DELETE FROM items WHERE receipt_id=?", (receipt_id,))
            self.connection.execute("DELETE FROM discounts WHERE receipt_id=?", (receipt_id,))
            self.connection.execute(
                """
                INSERT INTO receipts(
                    id, receipt_date, total_amount, articles_count, store,
                    receipt_html, indexed_ok, indexed_at
                ) VALUES(?,?,?,?,?,?,1,?)
                ON CONFLICT(id) DO UPDATE SET
                    receipt_date=excluded.receipt_date,
                    total_amount=excluded.total_amount,
                    articles_count=excluded.articles_count,
                    store=excluded.store,
                    receipt_html=excluded.receipt_html,
                    indexed_ok=1,
                    indexed_at=excluded.indexed_at
                """,
                (
                    receipt_id,
                    receipt_date,
                    detail_total,
                    detail_count,
                    store,
                    receipt_html,
                    dt.datetime.now().astimezone().isoformat(timespec="seconds"),
                ),
            )
            self._insert_items(receipt_id, items, receipt_date, store)
            self._insert_discounts(receipt_id, receipt_html)
        return len(items)

    def stats(self) -> dict[str, Any]:
        receipts = self.connection.execute(
            "SELECT COUNT(*) FROM receipts WHERE indexed_ok=1"
        ).fetchone()[0]
        pending = self.connection.execute(
            "SELECT COUNT(*) FROM receipts WHERE indexed_ok=0"
        ).fetchone()[0]
        items = self.connection.execute("SELECT COUNT(*) FROM items").fetchone()[0]
        distinct_items = self.connection.execute(
            "SELECT COUNT(DISTINCT CASE WHEN article_id <> '' THEN article_id ELSE normalized END) FROM items"
        ).fetchone()[0]

        today = dt.datetime.now().astimezone().date()
        current_month = today.strftime("%Y-%m")
        previous_month = (today.replace(day=1) - dt.timedelta(days=1)).strftime("%Y-%m")
        last_30_start = (today - dt.timedelta(days=29)).isoformat()

        spend_total, average_receipt = self.connection.execute(
            """
            SELECT COALESCE(SUM(total_amount), 0), COALESCE(AVG(total_amount), 0)
            FROM receipts
            WHERE indexed_ok=1 AND total_amount IS NOT NULL AND total_amount > 0
            """
        ).fetchone()
        current_month_spend = self.connection.execute(
            """
            SELECT COALESCE(SUM(total_amount), 0)
            FROM receipts
            WHERE indexed_ok=1 AND total_amount > 0 AND substr(receipt_date,1,7)=?
            """,
            (current_month,),
        ).fetchone()[0]
        previous_month_spend = self.connection.execute(
            """
            SELECT COALESCE(SUM(total_amount), 0)
            FROM receipts
            WHERE indexed_ok=1 AND total_amount > 0 AND substr(receipt_date,1,7)=?
            """,
            (previous_month,),
        ).fetchone()[0]
        last_30_days_spend = self.connection.execute(
            """
            SELECT COALESCE(SUM(total_amount), 0)
            FROM receipts
            WHERE indexed_ok=1 AND total_amount > 0 AND substr(receipt_date,1,10)>=?
            """,
            (last_30_start,),
        ).fetchone()[0]
        # A megkezdett hónapot az előző hónap ugyaneddig a napig tartó részével vetjük össze.
        previous_same_period = self.connection.execute(
            """
            SELECT COALESCE(SUM(total_amount), 0)
            FROM receipts
            WHERE indexed_ok=1 AND total_amount > 0
              AND substr(receipt_date,1,10) BETWEEN ? AND ?
            """,
            (previous_month + "-01", months_ago(today, 1).isoformat()),
        ).fetchone()[0]
        month_change_pct = None
        if float(previous_same_period or 0) > 0:
            month_change_pct = (
                (float(current_month_spend or 0) - float(previous_same_period))
                / float(previous_same_period)
                * 100.0
            )

        return {
            "receipts": receipts,
            "pending": pending,
            "items": items,
            "distinct_items": distinct_items,
            "last_refresh": self.get_meta("last_refresh"),
            "full_sync_complete": self.get_meta("full_sync_complete", "0") == "1",
            "spend_total": float(spend_total or 0),
            "average_receipt": float(average_receipt or 0),
            "current_month": current_month,
            "current_month_spend": float(current_month_spend or 0),
            "previous_month": previous_month,
            "previous_month_spend": float(previous_month_spend or 0),
            "previous_month_same_period_spend": float(previous_same_period or 0),
            "month_change_pct": month_change_pct,
            "savings_total": self.savings()["total"],
            "last_30_days_spend": float(last_30_days_spend or 0),
        }

    def monthly_spend(self, months: int = 12) -> list[dict[str, Any]]:
        months = max(1, min(int(months), 60))
        today = dt.datetime.now().astimezone().date()
        current_index = today.year * 12 + today.month - 1
        keys: list[str] = []
        for offset in range(months - 1, -1, -1):
            index = current_index - offset
            year, month0 = divmod(index, 12)
            keys.append(f"{year:04d}-{month0 + 1:02d}")
        rows = self.connection.execute(
            """
            SELECT substr(receipt_date,1,7) AS month,
                   COUNT(*) AS receipts,
                   COALESCE(SUM(total_amount),0) AS total
            FROM receipts
            WHERE indexed_ok=1 AND total_amount > 0
              AND substr(receipt_date,1,7) BETWEEN ? AND ?
            GROUP BY substr(receipt_date,1,7)
            ORDER BY month
            """,
            (keys[0], keys[-1]),
        ).fetchall()
        by_month = {
            str(row["month"]): {"receipts": int(row["receipts"] or 0), "total": float(row["total"] or 0)}
            for row in rows
        }
        return [
            {
                "month": key,
                "receipts": by_month.get(key, {}).get("receipts", 0),
                "total": by_month.get(key, {}).get("total", 0.0),
            }
            for key in keys
        ]

    def daily_spend(self, days: int = 30) -> list[dict[str, Any]]:
        days = max(1, min(int(days), 366))
        today = dt.datetime.now().astimezone().date()
        dates = [(today - dt.timedelta(days=offset)).isoformat() for offset in range(days - 1, -1, -1)]
        rows = self.connection.execute(
            """
            SELECT substr(receipt_date,1,10) AS day,
                   COUNT(*) AS receipts,
                   COALESCE(SUM(total_amount),0) AS total
            FROM receipts
            WHERE indexed_ok=1 AND total_amount > 0
              AND substr(receipt_date,1,10) BETWEEN ? AND ?
            GROUP BY substr(receipt_date,1,10)
            ORDER BY day
            """,
            (dates[0], dates[-1]),
        ).fetchall()
        by_day = {
            str(row["day"]): {"receipts": int(row["receipts"] or 0), "total": float(row["total"] or 0)}
            for row in rows
        }
        return [
            {
                "day": day,
                "receipts": by_day.get(day, {}).get("receipts", 0),
                "total": by_day.get(day, {}).get("total", 0.0),
            }
            for day in dates
        ]

    def top_receipts(self, limit: int = 10) -> list[sqlite3.Row]:
        return self.connection.execute(
            """
            SELECT id, receipt_date, total_amount, articles_count, store
            FROM receipts
            WHERE indexed_ok=1 AND total_amount > 0
            ORDER BY total_amount DESC, receipt_date DESC
            LIMIT ?
            """,
            (max(1, min(int(limit), 100)),),
        ).fetchall()

    def top_products(self, limit: int = 20) -> list[sqlite3.Row]:
        """Leggyakoribb termékek; a palackok betétdíja (Visszav.díj) nem termék, ezért kimarad."""
        return self.connection.execute(
            """
            SELECT CASE WHEN article_id <> '' THEN article_id ELSE normalized END AS product_key,
                   MAX(description) AS description,
                   COUNT(DISTINCT receipt_id) AS receipt_count,
                   COALESCE(SUM(quantity),0) AS quantity,
                   COALESCE(SUM(COALESCE(item_total, COALESCE(unit_price,0) * COALESCE(quantity,1))
                       - COALESCE((SELECT SUM(d.amount) FROM discounts d
                                   WHERE d.receipt_id=items.receipt_id AND d.line_no=items.line_no),0)),0) AS spend
            FROM items
            WHERE normalized NOT LIKE 'visszav%dij%'
            GROUP BY CASE WHEN article_id <> '' THEN article_id ELSE normalized END
            ORDER BY receipt_count DESC, quantity DESC, spend DESC
            LIMIT ?
            """,
            (max(1, min(int(limit), 200)),),
        ).fetchall()

    def store_stats(self, limit: int = 50) -> list[sqlite3.Row]:
        return self.connection.execute(
            """
            SELECT CASE WHEN trim(COALESCE(store,''))='' THEN 'Ismeretlen üzlet' ELSE store END AS store_name,
                   COUNT(*) AS receipt_count,
                   COALESCE(SUM(total_amount),0) AS spend,
                   COALESCE(AVG(total_amount),0) AS average_receipt
            FROM receipts
            WHERE indexed_ok=1 AND total_amount > 0
            GROUP BY CASE WHEN trim(COALESCE(store,''))='' THEN 'Ismeretlen üzlet' ELSE store END
            ORDER BY spend DESC, receipt_count DESC
            LIMIT ?
            """,
            (max(1, min(int(limit), 200)),),
        ).fetchall()

    @staticmethod
    def _search_where(query: str, filters: SearchFilter | None) -> tuple[str, list[Any]] | None:
        tokens = search_tokens(query)
        if not tokens:
            return None
        clauses: list[str] = []
        params: list[Any] = []
        for token in tokens:
            clauses.append(
                "(normalized LIKE ? ESCAPE '\\' OR lower(article_id) LIKE ? ESCAPE '\\' OR "
                "lbk_norm(store) LIKE ? ESCAPE '\\' OR lower(receipt_date) LIKE ? ESCAPE '\\')"
            )
            escaped = re.sub(r"([%_\\])", r"\\\1", token)
            params.extend([f"%{escaped}%"] * 4)
        if filters and filters.months:
            clauses.append("substr(receipt_date,1,10) >= ?")
            today = dt.datetime.now().astimezone().date()
            params.append(months_ago(today, filters.months).isoformat())
        elif filters and filters.year:
            clauses.append("substr(receipt_date,1,4) = ?")
            params.append(filters.year)
        if filters and filters.store:
            clauses.append("store = ?")
            params.append(filters.store)
        return " AND ".join(clauses), params

    def search(
        self, query: str, limit: int = SEARCH_LIMIT, filters: SearchFilter | None = None
    ) -> list[sqlite3.Row]:
        where = self._search_where(query, filters)
        if where is None:
            return []
        sql = f"""
            SELECT id, receipt_id, line_no, article_id, description, normalized, quantity,
                   unit_price, item_total, receipt_date, store
            FROM items
            WHERE {where[0]}
            ORDER BY receipt_date DESC, id DESC
            LIMIT ?
        """
        return self.connection.execute(sql, [*where[1], limit]).fetchall()

    def search_count(self, query: str, filters: SearchFilter | None = None) -> int:
        where = self._search_where(query, filters)
        if where is None:
            return 0
        return self.connection.execute(f"SELECT COUNT(*) FROM items WHERE {where[0]}", where[1]).fetchone()[0]

    def years(self) -> list[str]:
        return [row[0] for row in self.connection.execute(
            "SELECT DISTINCT substr(receipt_date,1,4) y FROM receipts "
            "WHERE indexed_ok=1 AND length(receipt_date)>=10 ORDER BY y DESC")]

    def stores(self) -> list[str]:
        """Látogatott üzletek, a leggyakoribbal kezdve."""
        return [row[0] for row in self.connection.execute(
            "SELECT store FROM receipts WHERE indexed_ok=1 AND trim(COALESCE(store,''))<>'' "
            "GROUP BY store ORDER BY COUNT(*) DESC, store")]

    def price_history(self, article_id: str, normalized: str) -> list[dict[str, Any]]:
        """Egy termék vásárlásai időrendben; a fizetett egységár a kedvezmény utáni ár."""
        column, key = ("article_id", article_id) if article_id else ("normalized", normalized)
        rows = self.connection.execute(
            f"""
            SELECT receipt_id, line_no, receipt_date, store, description, quantity, unit_price, item_total,
                   COALESCE((SELECT SUM(d.amount) FROM discounts d
                             WHERE d.receipt_id=items.receipt_id AND d.line_no=items.line_no),0) AS discount
            FROM items WHERE {column}=? ORDER BY receipt_date, id
            """,
            (key,),
        ).fetchall()
        result = []
        for row in rows:
            quantity = float(row["quantity"] or 1) or 1.0
            gross = row["item_total"] if row["item_total"] is not None else (row["unit_price"] or 0) * quantity
            shelf = row["unit_price"] if row["unit_price"] is not None else gross / quantity
            # Kedvezmény nélkül a pontos polci ár kell, nem a kerekített sorösszeg hányadosa.
            paid = shelf - row["discount"] / quantity
            result.append({**dict(row), "quantity": quantity, "shelf": float(shelf), "paid": float(paid)})
        # A sztornó nem vásárlás, a negatív ára elrontaná a legolcsóbb árat.
        return [row for row in result if row["paid"] >= 0] or result

    def savings(self) -> dict[str, float]:
        plus, other = self.connection.execute(
            "SELECT COALESCE(SUM(CASE WHEN label LIKE 'LIDL PLUS%' THEN amount END),0), "
            "COALESCE(SUM(CASE WHEN label NOT LIKE 'LIDL PLUS%' THEN amount END),0) FROM discounts"
        ).fetchone()
        return {"plus": float(plus), "other": float(other), "total": float(plus + other)}

    def monthly_savings(self, months: int = 12) -> list[dict[str, Any]]:
        by_month = {row[0]: (row[1], row[2]) for row in self.connection.execute(
            """
            SELECT substr(r.receipt_date,1,7),
                   COALESCE(SUM(CASE WHEN d.label LIKE 'LIDL PLUS%' THEN d.amount END),0),
                   COALESCE(SUM(CASE WHEN d.label NOT LIKE 'LIDL PLUS%' THEN d.amount END),0)
            FROM discounts d JOIN receipts r ON r.id=d.receipt_id
            GROUP BY 1
            """)}
        result = []
        for row in self.monthly_spend(months):
            plus, other = by_month.get(row["month"], (0.0, 0.0))
            result.append({"month": row["month"], "plus": float(plus), "other": float(other),
                           "total": float(plus + other)})
        return result

    def backup(self, path: Path | None = None) -> Path:
        path = _output_path(path, BACKUP_DIR, "lidl-mentes", ".sqlite3")
        # Előbb ideiglenes néven, hogy hiba esetén ne maradjon épnek látszó, félkész mentés.
        temp = path.with_name(path.name + ".tmp")
        try:
            temp.touch(mode=0o600)
            target = sqlite3.connect(temp)
            try:
                self.connection.backup(target)
                target.execute("PRAGMA journal_mode=DELETE")
                if target.execute("PRAGMA integrity_check").fetchone()[0] != "ok":
                    raise ValueError("a mentés ellenőrzése nem sikerült")
            finally:
                target.close()
            temp.replace(path)
        finally:
            temp.unlink(missing_ok=True)
        return path

    def restore(self, source_path: Path) -> Path:
        """Visszatöltés ellenőrzött mentésből; előtte a jelenlegi indexet is elmenti."""
        source_path = Path(source_path).expanduser()
        if not source_path.is_file():
            raise ValueError(f"nincs ilyen fájl: {source_path}")
        if source_path.resolve() == self.path.resolve():
            raise ValueError("ez maga az élő adatbázis, nem mentés")
        # Ellenőrzött, külön példányból dolgozunk; az eredeti mentés érintetlen marad.
        source = sqlite3.connect(":memory:")
        try:
            try:
                origin = sqlite3.connect(f"{source_path.resolve().as_uri()}?mode=ro", uri=True)
                try:
                    origin.backup(source)
                finally:
                    origin.close()
                healthy = source.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
                columns = {t: {row[1] for row in source.execute(f"PRAGMA table_info({t})")}
                           for t in ("meta", "receipts", "items")}
            except sqlite3.DatabaseError as error:
                raise ValueError(f"nem olvasható SQLite-mentés ({error})") from error
            if not healthy:
                raise ValueError("a mentés sérült")
            needed = {
                "meta": {"key", "value"},
                "receipts": {"id", "receipt_date", "total_amount", "articles_count", "store",
                             "receipt_html", "indexed_ok", "indexed_at"},
                "items": {"id", "receipt_id", "line_no", "article_id", "description", "normalized", "quantity",
                          "unit_price", "item_total", "tax_type", "receipt_date", "store"},
            }
            if any(not needed[t] <= columns[t] for t in needed):
                raise ValueError("ez nem az asztali Lidl blokkkereső mentése")
            safety = self.backup()
            source.backup(self.connection)
        finally:
            source.close()
        self.connection.execute("PRAGMA journal_mode=WAL")
        self._prepare()
        return safety

    def export_csv(self, path: Path | None = None) -> tuple[Path, int]:
        """Minden tétel, magyar táblázatkezelőhöz: pontosvessző, tizedesvessző, UTF-8 BOM."""
        path = _output_path(path, EXPORT_DIR, "lidl-tetelek", ".csv")

        def number(value: Any) -> str:
            return "" if value is None else f"{float(value):.3f}".rstrip("0").rstrip(".").replace(".", ",")

        rows = self.connection.execute(
            """
            SELECT i.*, COALESCE((SELECT SUM(d.amount) FROM discounts d
                                  WHERE d.receipt_id=i.receipt_id AND d.line_no=i.line_no),0) AS discount
            FROM items i ORDER BY i.receipt_date DESC, i.receipt_id, i.line_no
            """
        ).fetchall()
        path.touch(mode=0o600)
        with path.open("w", encoding="utf-8-sig", newline="") as handle:
            writer = csv.writer(handle, delimiter=";")
            writer.writerow(["Dátum", "Üzlet", "Termék", "Cikkszám", "Mennyiség", "Egységár",
                             "Összeg", "Kedvezmény", "Fizetett", "Blokkazonosító"])
            for row in rows:
                gross = row["item_total"]
                if gross is None:
                    gross = (row["unit_price"] or 0) * (row["quantity"] or 1)
                writer.writerow([
                    (row["receipt_date"] or "")[:10], row["store"], row["description"], row["article_id"],
                    number(row["quantity"]), number(row["unit_price"]), number(gross),
                    number(row["discount"]), number(gross - row["discount"]), row["receipt_id"],
                ])
        return path, len(rows)

    def receipt(self, receipt_id: str) -> sqlite3.Row | None:
        return self.connection.execute(
            "SELECT * FROM receipts WHERE id=?", (receipt_id,)
        ).fetchone()

    def receipts(self, limit: int = 10000) -> list[sqlite3.Row]:
        return self.connection.execute(
            """
            SELECT id, receipt_date, total_amount, articles_count, store
            FROM receipts
            WHERE indexed_ok=1
            ORDER BY receipt_date DESC, id DESC
            LIMIT ?
            """,
            (limit,),
        ).fetchall()

    def clear_index(self) -> None:
        with self.connection:
            self.connection.execute("DELETE FROM items")
            self.connection.execute("DELETE FROM receipts")
            self.connection.execute("DELETE FROM meta")


def _output_path(path: Path | None, folder: Path, stem: str, suffix: str) -> Path:
    if path is None:
        stamp = dt.datetime.now().strftime("%Y-%m-%d_%H%M%S")
        path = folder / f"{stem}-{stamp}{suffix}"
        number = 2
        while path.exists():
            path = folder / f"{stem}-{stamp}-{number}{suffix}"
            number += 1
    path = Path(path).expanduser()
    if path.exists():
        raise ValueError(f"már létezik, nem írom felül: {path}")
    if not path.parent.exists():
        path.parent.mkdir(parents=True, mode=0o700)
    return path


def price_summary(rows: list[dict[str, Any]]) -> str:
    """Egysoros összegzés a fizetett (kedvezményes) egységárakból."""
    low = min(rows, key=lambda row: row["paid"])
    high = max(rows, key=lambda row: row["paid"])
    last = rows[-1]
    average = sum(row["paid"] for row in rows) / len(rows)
    return (
        f"legolcsóbb: {money(low['paid'])} ({pretty_date(low['receipt_date'])[:10]}) · "
        f"legdrágább: {money(high['paid'])} ({pretty_date(high['receipt_date'])[:10]}) · "
        f"legutóbb: {money(last['paid'])} · átlag: {money(round(average))}"
    )


def print_price_history(database: Database, query: str, filters: SearchFilter) -> None:
    seen: list[tuple[str, str]] = []
    for row in database.search(query, limit=100000, filters=filters):
        key = (row["article_id"], "") if row["article_id"] else ("", row["normalized"])
        if key not in seen:
            seen.append(key)
    if not seen:
        print("Nincs találat.")
        return
    for key in seen[:20]:
        rows = database.price_history(*key)
        print(f"\n{rows[-1]['description']} · cikkszám: {key[0] or '–'} · {len(rows)} vásárlás")
        print("  " + price_summary(rows))
        for row in rows:
            extra = f" (polci ár: {money(row['shelf'])})" if row["discount"] else ""
            print(f"  {pretty_date(row['receipt_date'])[:10]}  {money(row['paid']):>12}{extra}  {row['store']}")
    if len(seen) > 20:
        print(f"\nTovábbi {len(seen) - 20} termék is egyezik. Pontosítsd a keresést.")


class LidlConnectionError(RuntimeError):
    pass


class LoginNeededError(LidlConnectionError):
    """A mentett munkamenet hiányzik vagy lejárt; a felhasználónak újra be kell lépnie."""


class _LidlRedirects(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):  # type: ignore[no-untyped-def]
        parts = urllib.parse.urlsplit(newurl)
        # A sütik miatt sem idegen kiszolgálóra, sem titkosítatlan kapcsolatra nem léphet át.
        if not LIDL_HOST.search(parts.hostname or "") or parts.scheme != urllib.parse.urlsplit(BASE_URL).scheme:
            raise urllib.error.URLError(f"váratlan átirányítás: {parts.hostname}")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


class LidlSession:
    """A belépőablakban szerzett munkamenet. A Lidl belépési jegye fél óráig él, ezt csendben megújítja."""

    TICKETS = ("authToken", "ldi-customertoken", "ldi-user-context")

    def __init__(self, user_agent: str, cookies: list[dict[str, Any]], saved: str = "") -> None:
        self.user_agent = user_agent
        self.saved = saved or dt.datetime.now().astimezone().isoformat(timespec="seconds")
        self.jar = CookieJar()
        for c in cookies:
            self.jar.set_cookie(Cookie(
                0, c["name"], c["value"], None, False, c["domain"], True, c["domain"].startswith("."),
                c["path"], True, c["secure"], c["expires"], c["expires"] is None, None, None, {},
            ))

    @classmethod
    def load(cls) -> "LidlSession":
        try:
            data = json.loads(SESSION_PATH.read_text(encoding="utf-8"))
            return cls(data["user_agent"], data["cookies"], data["saved"])
        except FileNotFoundError:
            raise LoginNeededError("Még nem léptél be a Lidl-fiókodba.") from None
        except (ValueError, KeyError, TypeError, AttributeError):
            raise LoginNeededError("A mentett belépés nem olvasható, lépj be újra.") from None

    def save(self) -> None:
        data = {"user_agent": self.user_agent, "saved": self.saved, "cookies": [
            {"name": c.name, "value": c.value, "domain": c.domain, "path": c.path,
             "secure": c.secure, "expires": c.expires} for c in self.jar]}
        temp = SESSION_PATH.with_suffix(".tmp")
        temp.unlink(missing_ok=True)
        with os.fdopen(os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w", encoding="utf-8") as handle:
            json.dump(data, handle)
        temp.replace(SESSION_PATH)

    def _get(self, url: str, accept: str) -> tuple[int, str, str, str]:
        """(HTTP-állapot, végső cím, tartalom, Retry-After); hálózati hibánál az állapot 0."""
        opener = urllib.request.build_opener(_LidlRedirects, urllib.request.HTTPCookieProcessor(self.jar))
        request = urllib.request.Request(url, headers={"User-Agent": self.user_agent, "Accept": accept})
        try:
            with opener.open(request, timeout=30) as response:
                return response.status, response.url, response.read().decode("utf-8", "replace"), ""
        except urllib.error.HTTPError as error:
            return error.code, error.url or url, "", str(error.headers.get("Retry-After") or "")
        except (OSError, http.client.HTTPException) as error:
            return 0, url, str(getattr(error, "reason", error)), ""

    def _get_retrying(self, url: str, accept: str) -> tuple[int, str, str]:
        for wait in (2, 5, 15, None):
            status, final, text, retry_after = self._get(url, accept)
            if wait is None or status not in (0, 429, 500, 502, 503, 504):
                break
            if retry_after.isdigit():
                wait = min(60, max(wait, int(retry_after)))
            print(f"Átmeneti hiba ({'hálózat' if status == 0 else f'HTTP {status}'}), újra {wait} mp múlva…", flush=True)
            time.sleep(wait)
        if status == 0:
            raise LidlConnectionError(f"A Lidl nem érhető el: {text}")
        return status, final, text

    def renew(self) -> None:
        """Új belépési jegy jelszó nélkül, a Lidl-fiók még élő munkamenetével."""
        old = [c for c in self.jar if c.name in self.TICKETS]
        for c in old:
            self.jar.clear(c.domain, c.path, c.name)
        try:
            status, final, _ = self._get_retrying(HOME_URL, "text/html")
        except LidlConnectionError:
            for c in old:
                self.jar.set_cookie(c)
            raise
        if any(c.name == "authToken" for c in self.jar):
            self.save()
            return
        if status >= 500 or status == 429:
            raise LidlConnectionError(f"A Lidl belépési oldala most nem működik (HTTP {status}).")
        raise LoginNeededError("Lejárt a Lidl-belépésed.")

    def fetch_json(self, url: str) -> tuple[int, Any]:
        for attempt in (1, 2):
            status, _, text = self._get_retrying(url, "application/json")
            try:
                data = json.loads(text) if status == 200 else None
            except ValueError:
                # JSON helyett weboldal: a kiszolgáló a belépési oldalra irányított.
                status, data = 401, None
            if status != 401 or attempt == 2:
                break
            self.renew()
        if status == 401:
            raise LoginNeededError("A Lidl nem fogadta el a mentett belépést.")
        return status, data


def _can_open_window() -> bool:
    return bool(sys.stdin.isatty() and (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")))


def login_in_window() -> None:
    """Belépés külön folyamatban nyíló ablakban, hogy a terminálos felületet ne zavarhassa."""
    print("Megnyitom a Lidl belépőablakát. Belépés után magától bezárul…", flush=True)
    result = subprocess.run([sys.executable, os.path.abspath(__file__), "--login-window"],
                            stderr=subprocess.DEVNULL, check=False)
    if result.returncode == 3:
        raise LidlConnectionError(
            "A belépőablakhoz hiányzik egy csomag. Telepítés: sudo apt install python3-gi gir1.2-webkit2-4.1"
        )
    if result.returncode == 4:
        raise LidlConnectionError("Nincs elérhető grafikus képernyő. A gép asztaláról lépj be, ne SSH-n.")
    if result.returncode != 0:
        raise LoginNeededError("A belépés nem fejeződött be.")
    print("Sikeres belépés.", flush=True)


def run_login_window() -> int:
    """0 = kész, 1 = félbehagyva, 3 = hiányzó csomag, 4 = nincs képernyő."""
    try:
        import gi

        gi.require_version("Gtk", "3.0")
        gi.require_version("WebKit2", "4.1")
        from gi.repository import GLib, Gtk, WebKit2
    except (ImportError, ValueError):
        return 3
    if not Gtk.init_check([])[0]:
        return 4

    # Memóriában tartott böngészőadat: lemezre csak a session.json kerül.
    context = WebKit2.WebContext.new_ephemeral()
    view = WebKit2.WebView.new_with_context(context)
    window = Gtk.Window(title="Lidl belépés")
    window.set_default_size(520, 820)
    address = Gtk.Label(xalign=0, margin=6)
    address.set_ellipsize(3)
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
    box.pack_start(address, False, False, 0)
    box.pack_start(view, True, True, 0)
    window.add(box)
    state = {"busy": False, "done": False}
    script = (
        f"const r = await fetch({json.dumps(API_LIST.format(page=1))}, {{credentials: 'include', cache: 'no-store', "
        "headers: {Accept: 'application/json'}}); "
        "return r.ok && Array.isArray((await r.json()).items) ? 'ok' : 'nem';"
    )

    def show_address(*_: Any) -> None:
        # Látsszon, melyik oldalra írja a felhasználó a jelszavát.
        parts = urllib.parse.urlsplit(view.get_uri() or "")
        address.set_text(f"{'🔒' if parts.scheme == 'https' else '⚠'} {parts.netloc}")

    def on_cookies(manager: Any, result: Any) -> None:
        cookies = []
        for c in manager.get_all_cookies_finish(result):
            if LIDL_HOST.search((c.get_domain() or "").lstrip(".")):
                expires = c.get_expires()
                cookies.append({"name": c.get_name(), "value": c.get_value(), "domain": c.get_domain(),
                                "path": c.get_path() or "/", "secure": bool(c.get_secure()),
                                "expires": expires.to_unix() if expires else None})
        LidlSession(view.get_settings().get_user_agent(), cookies).save()
        state["done"] = True
        window.destroy()

    def on_probe(_view: Any, result: Any) -> None:
        try:
            ok = view.call_async_javascript_function_finish(result).to_string() == "ok"
        except GLib.Error:
            ok = False
        if ok:
            context.get_cookie_manager().get_all_cookies(None, on_cookies)
        else:
            state["busy"] = False

    def probe() -> bool:
        same_host = urllib.parse.urlsplit(view.get_uri() or "").netloc == urllib.parse.urlsplit(BASE_URL).netloc
        if same_host and not state["busy"] and not view.is_loading():
            state["busy"] = True
            view.call_async_javascript_function(script, -1, None, None, None, None, on_probe)
        return False

    def on_load(_view: Any, event: Any) -> None:
        if event == WebKit2.LoadEvent.FINISHED:
            GLib.timeout_add(1000, probe)

    view.connect("notify::uri", show_address)
    view.connect("load-changed", on_load)
    view.connect("create", lambda _view, action: view.load_request(action.get_request()))
    window.connect("destroy", Gtk.main_quit)
    window.show_all()
    view.load_uri(HOME_URL)
    Gtk.main()
    return 0 if state["done"] else 1


class LidlClient:
    """Lekérések a mentett munkamenettel; szükség esetén, ha van képernyő, egyszer belépést kér."""

    def __init__(self) -> None:
        self.session: LidlSession | None = None

    def fetch_json(self, url: str) -> tuple[int, Any]:
        try:
            if self.session is None:
                self.session = LidlSession.load()
            return self.session.fetch_json(url)
        except LoginNeededError as error:
            if not _can_open_window():
                raise LoginNeededError(f"{error} Belépés az asztalról: lidl-blokkkereso --login") from None
            print(error, flush=True)
            login_in_window()
            self.session = LidlSession.load()
            return self.session.fetch_json(url)


def logout() -> None:
    SESSION_PATH.unlink(missing_ok=True)
    print("A mentett Lidl-belépés törölve erről a gépről.")


def session_status() -> bool:
    if USE_FIREFOX:
        return session_status_firefox()
    try:
        session = LidlSession.load()
        status, data = session.fetch_json(API_LIST.format(page=1))
    except LidlConnectionError as error:
        print(error)
        return False
    if status != 200 or not isinstance(data, dict):
        print(f"A Lidl hibát jelzett (HTTP {status}).")
        return False
    print(f"Érvényes Lidl-belépés · blokkok a fiókban: {data.get('totalCount', '?')} · belépés: {pretty_date(session.saved)}")
    return True


def sync_index(database: Database, full: bool = False) -> None:
    if USE_FIREFOX:
        sync_index_firefox(database, full)
        return
    print("\nLidl indexfrissítés")
    print("=" * 60)
    client = LidlClient()
    # Félbeszakadt bejárás után a már ismert blokkoknál nem szabad megállni.
    walk_all = full or database.get_meta("list_walk_complete") != "1"
    page = 1
    while True:
        status, data = client.fetch_json(API_LIST.format(page=page))
        items = data.get("items") if isinstance(data, dict) else None
        if status != 200 or not isinstance(items, list):
            raise LidlConnectionError(f"A blokklista {page}. oldala nem tölthető le (HTTP {status}).")
        if page == 1:
            database.set_meta("list_walk_complete", "0")
        total = int(data.get("totalCount") or len(items))
        pages = max(1, -(-total // max(1, int(data.get("size") or 10))))
        new = database.upsert_metadata([item for item in items if isinstance(item, dict)])
        print(f"Blokklista {page}/{pages} · új: {len(new)}", flush=True)
        if page >= pages or not items or not (walk_all or new):
            break
        page += 1
        time.sleep(0.25)
    database.set_meta("list_walk_complete", "1")
    if page >= pages:
        database.set_meta("full_sync_complete", "1")

    pending = database.pending_rows()
    imported = failures = 0
    for index, row in enumerate(pending, start=1):
        ticket = {"id": row["id"], "date": row["receipt_date"], "totalAmount": row["total_amount"],
                  "articlesCount": row["articles_count"], "store": row["store"]}
        status, data = client.fetch_json(API_DETAIL.format(receipt_id=urllib.parse.quote(row["id"], safe="")))
        try:
            if status != 200 or not isinstance(data, dict):
                raise ValueError(f"HTTP {status}")
            # Azonnal mentjük, így megszakításkor a már letöltött blokk megmarad.
            database.save_detail(ticket, data)
            imported += 1
        except (ValueError, TypeError, AttributeError) as error:
            failures += 1
            print(f"  HIBÁS blokk ({pretty_date(row['receipt_date'])}): {error}")
        print(f"Blokkok letöltése {index}/{len(pending)}", flush=True)
        time.sleep(0.35)

    database.set_meta("last_refresh", dt.datetime.now().astimezone().isoformat(timespec="seconds"))
    stats = database.stats()
    print(f"Kész. Új blokk: {imported}" + (f" · hibás: {failures}" if failures else "")
          + f" · index: {stats['receipts']} blokk, {stats['items']} tétel.")


class BrowserBridgeError(RuntimeError):
    pass


class BrowserBridgeNoResponseError(BrowserBridgeError):
    # Retryzható eset: a Firefox-kiegészítő a startup ablakban nem jelentkezett.
    pass


def open_in_normal_firefox(url: str) -> None:
    """A felhasználó valódi Firefoxát nyitja meg; sem Playwright, sem külön profil nincs."""
    for executable in ("firefox", "firefox-esr"):
        path = shutil.which(executable)
        if path:
            try:
                subprocess.Popen(
                    [path, "--new-tab", url],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                return
            except OSError:
                pass
    webbrowser.open(url, new=2)


def open_login_page() -> None:
    if not USE_FIREFOX:
        try:
            print("A mentett belépés ellenőrzése…", flush=True)
            status, _ = LidlSession.load().fetch_json(API_LIST.format(page=1))
        except LoginNeededError as error:
            print(error)
            login_in_window()
            return
        if status != 200:
            raise LidlConnectionError(f"A Lidl hibát jelzett (HTTP {status}).")
        print("Már be vagy lépve, nincs teendőd. Másik fiókhoz előbb: lidl-blokkkereso --logout")
        return
    print("Megnyitom a Lidl bejelentkezést a normál Firefoxban.")
    print("Belépés után indítsd újra a frissítést.")
    open_in_normal_firefox(LOGIN_URL)


def open_online(receipt_id: str) -> None:
    open_in_normal_firefox(DETAIL_URL.format(receipt_id=receipt_id))


def _ensure_v3_bridge_installed() -> None:
    missing: list[str] = []
    if not V3_HOST_MANIFEST.is_file():
        missing.append(str(V3_HOST_MANIFEST))
    if not V3_HOST_HELPER.is_file():
        missing.append(str(V3_HOST_HELPER))
    if missing:
        raise BrowserBridgeError(
            "A v3 Native Messaging host nincs telepítve. Hiányzik:\n  - "
            + "\n  - ".join(missing)
            + "\nFuttasd az aktuális v3 kiadás install-v3.sh telepítőjét."
        )


def _new_run_id(prefix: str) -> str:
    stamp = dt.datetime.now().strftime("%Y%m%d-%H%M%S")
    return f"{prefix}-{stamp}-{os.getpid()}-{secrets.token_hex(4)}"


def _run_dir(run_id: str) -> Path:
    return V3_RUNS_DIR / run_id


def _read_run_status(run_id: str) -> dict[str, Any] | None:
    path = _run_dir(run_id) / "status.json"
    if not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else None
    except (OSError, ValueError, json.JSONDecodeError):
        return None


def _cleanup_old_v3_runs(max_age_days: int = 7) -> None:
    cutoff = time.time() - max_age_days * 86400
    try:
        entries = list(V3_RUNS_DIR.iterdir())
    except OSError:
        return
    for entry in entries:
        try:
            if entry.is_dir() and entry.stat().st_mtime < cutoff:
                shutil.rmtree(entry, ignore_errors=True)
        except OSError:
            pass


def _wait_for_v3_run(run_id: str, timeout: int) -> dict[str, Any]:
    """Várakozás a bridge-re; a néma indulási és elakadt futási hibákat külön jelzi."""
    started = time.monotonic()
    deadline = started + timeout
    # Ha a kiegészítő egyáltalán nem válaszol, ne várjunk 10 percet.
    startup_timeout = min(30, timeout)
    stall_timeout = min(90, timeout)
    last_progress = started
    last_signature: tuple[Any, ...] | None = None
    last_line = ""
    last_wait_notice = 0
    while time.monotonic() < deadline:
        now = time.monotonic()
        status = _read_run_status(run_id)
        if status:
            state = str(status.get("state") or "")
            phase = str(status.get("phase") or "")
            signature = (
                state, phase, status.get("listPage"), status.get("detailDone"),
                status.get("updatedAt"), status.get("message"),
            )
            if signature != last_signature:
                last_signature = signature
                last_progress = now
            if phase == "list":
                line = (
                    f"Firefox: blokklista {status.get('listPage', 0)}/{status.get('totalPages', '?')}"
                    f" · új ezen az oldalon: {status.get('unknownOnPage', 0)}"
                )
            elif phase == "details":
                line = (
                    f"Firefox: blokkok {status.get('detailDone', 0)}/{status.get('detailTotal', 0)}"
                    f" · hibás: {status.get('failures', 0)}"
                )
            elif phase == "probe":
                line = f"Firefox: munkamenet ellenőrzése · HTTP {status.get('httpStatus', '?')}"
            else:
                line = str(status.get("message") or phase or state)
            if line and line != last_line:
                print(line, flush=True)
                last_line = line
            if state == "done":
                return status
            if state == "error":
                raise BrowserBridgeError(str(status.get("message") or "A Firefox bridge hibát jelzett."))
            if now - last_progress >= stall_timeout:
                raise BrowserBridgeError(
                    f"{int(stall_timeout)} másodperce nincs előrehaladás a Firefoxban "
                    f"(fázis: {phase or 'ismeretlen'}). A futás naplója: "
                    f"{_run_dir(run_id) / 'status.json'}"
                )
        elif now - started >= startup_timeout:
            raise BrowserBridgeNoResponseError(
                f"{int(startup_timeout)} másodpercen belül semmilyen válasz nem érkezett "
                "a Firefox kiegészítőtől.\n"
                "Ellenőrizd az about:addons oldalon, hogy a Lidl blokkkereső v3 aktív-e; "
                "a megnyílt Lidl-lap címsorában megmaradt-e az lbk_v3_run= paraméter; "
                "és megjelent-e a jobb alsó sarokban a kiegészítő állapotjelzője.\n"
                "Részletes hibák: about:debugging#/runtime/this-firefox → Lidl blokkkereső → Inspect. "
                f"Futás: {_run_dir(run_id)}"
            )
        # Csak tájékoztat: a felhasználó lássa, hogy nem fagyott le a TUI.
        elapsed = int(now - started)
        if elapsed >= 5 and elapsed // 15 > last_wait_notice and not status:
            last_wait_notice = elapsed // 15
            print(f"Firefox válaszára várakozás: {elapsed}/{int(startup_timeout)} mp…", flush=True)
        time.sleep(0.25)

    raise BrowserBridgeError(
        f"Időtúllépés ({timeout} mp). Utolsó állapot: "
        f"{_run_dir(run_id) / 'status.json'}. "
        "A Firefox tovább dolgozhat; új szinkron előtt ellenőrizd az állapotát."
    )


def _trigger_url(run_id: str, mode: str | None = None, probe: bool = False) -> str:
    suffix = f"&lbk_v3_run={run_id}"
    if probe:
        suffix += "&lbk_v3_probe=1"
    else:
        suffix += f"&lbk_v3_mode={mode or 'incremental'}"
    suffix += f"&lbk_v3_ts={int(time.time())}"
    return HOME_URL + suffix


def _start_v3_run(
    prefix: str,
    timeout: int,
    *,
    mode: str | None = None,
    probe: bool = False,
) -> tuple[str, Path, dict[str, Any]]:
    # Teljes startup-válaszhiánynál limitált automatikus újrapróbálás.
    # Minden próbálkozás külön runId-t kap.
    attempts = V3_STARTUP_RETRIES + 1
    last_error: BrowserBridgeNoResponseError | None = None

    for attempt in range(1, attempts + 1):
        run_id = _new_run_id(prefix)
        run_dir = _run_dir(run_id)
        run_dir.mkdir(parents=True, exist_ok=True)
        open_in_normal_firefox(_trigger_url(run_id, mode=mode, probe=probe))

        try:
            status = _wait_for_v3_run(run_id, timeout)
            return run_id, run_dir, status
        except BrowserBridgeNoResponseError as error:
            last_error = error
            if attempt >= attempts:
                raise
            print(
                "Firefox-kiegészítő: az első triggerre nem érkezett válasz. "
                f"Automatikus újrapróbálás {attempt}/{V3_STARTUP_RETRIES}…",
                flush=True,
            )
            time.sleep(1.0)

    assert last_error is not None
    raise last_error


def print_firefox_info() -> None:
    print("Firefox v3 bridge:")
    print(f"- Native host manifest: {V3_HOST_MANIFEST} · {'OK' if V3_HOST_MANIFEST.is_file() else 'HIÁNYZIK'}")
    print(f"- Native host helper:   {V3_HOST_HELPER} · {'OK' if V3_HOST_HELPER.is_file() else 'HIÁNYZIK'}")
    print(f"- Extension ID:         {V3_EXTENSION_ID}")
    print("- Az extension tényleges futását a --session-status ellenőrzi.")


def session_status_firefox() -> bool:
    try:
        _ensure_v3_bridge_installed()
        _cleanup_old_v3_runs()
        print("Normál Firefox Lidl-munkamenetének ellenőrzése v3 bridge-dzsel…")
        run_id, _, status = _start_v3_run(
            "probe",
            V3_PROBE_TIMEOUT_SECONDS,
            probe=True,
        )
        http_status = int(status.get("httpStatus") or 0)
        if http_status == 200 and status.get("ok"):
            print(
                "Érvényes Lidl-munkamenet · "
                f"HTTP 200 · totalCount: {status.get('totalCount', '?')}"
            )
            if not V3_KEEP_RUNS:
                shutil.rmtree(_run_dir(run_id), ignore_errors=True)
            return True
        print(f"Nincs érvényes Lidl-munkamenet (HTTP {http_status}).")
        if not V3_KEEP_RUNS:
            shutil.rmtree(_run_dir(run_id), ignore_errors=True)
        return False
    except BrowserBridgeError as error:
        print(f"HIBA: {error}")
        return False

def chunks(values: list[Any], size: int) -> Iterable[list[Any]]:
    for index in range(0, len(values), size):
        yield values[index : index + size]


def sync_index_firefox(database: Database, full: bool = False) -> None:
    print("\nLidl indexfrissítés · v3 Firefox bridge")
    print("=" * 60)
    _ensure_v3_bridge_installed()
    _cleanup_old_v3_runs()

    mode = "full" if full else "incremental"
    if full:
        print("Teljes listaellenőrzés a normál Firefoxban.")
    elif database.get_meta("list_walk_complete") != "1":
        print("Az előző listaletöltés nem ért végig (vagy régebbi verzióval készült): most minden listaoldalt átnézek.")
    else:
        print("Inkrementális frissítés a normál Firefoxban.")

    run_id, run_dir, status = _start_v3_run(
        "sync",
        V3_SYNC_TIMEOUT_SECONDS,
        mode=mode,
    )
    details_dir = run_dir / "details"
    detail_files = sorted(details_dir.glob("*.json")) if details_dir.is_dir() else []

    imported = 0
    failures = 0
    item_total = 0
    for index, detail_file in enumerate(detail_files, start=1):
        try:
            payload = json.loads(detail_file.read_text(encoding="utf-8"))
            if not payload.get("ok"):
                failures += 1
                print(f"  HIBÁS blokk {payload.get('receiptId', '?')}: {payload.get('error', 'ismeretlen hiba')}")
                continue
            ticket = payload.get("ticket")
            detail = payload.get("detail")
            if not isinstance(ticket, dict) or not isinstance(detail, dict):
                raise ValueError("hiányos detail payload")
            item_total += database.save_detail(ticket, detail)
            imported += 1
        except Exception as error:
            failures += 1
            print(f"  HIBÁS detail fájl {detail_file.name}: {error}")
        print(f"Helyi indexelés: {index}/{len(detail_files)} · hibás: {failures}", end="\r", flush=True)
    if detail_files:
        print()

    if full or bool(status.get("reachedLastPage")):
        database.set_meta("full_sync_complete", "1")
    database.set_meta("last_refresh", dt.datetime.now().astimezone().isoformat(timespec="seconds"))
    stats = database.stats()

    if not detail_files and int(status.get("pendingCount") or 0) == 0:
        print(f"Nincs feldolgozatlan új blokk. Index: {stats['receipts']} blokk, {stats['items']} tétel.")
        if not V3_KEEP_RUNS:
            shutil.rmtree(run_dir, ignore_errors=True)
        return

    print(
        f"Kész. {stats['receipts']} blokk, {stats['items']} tétel. "
        f"Most indexelt blokk: {imported}; tétel: {item_total}; "
        f"Firefox-hiba: {int(status.get('failures') or 0)}; helyi hiba: {failures}; "
        f"függő blokk: {stats['pending']}."
    )
    if not V3_KEEP_RUNS and failures == 0 and int(status.get("failures") or 0) == 0:
        shutil.rmtree(run_dir, ignore_errors=True)

def terminal_pause(message: str = "Folytatáshoz nyomj ENTER-t…") -> None:
    try:
        input(message)
    except EOFError:
        pass


def wrap_text(value: str, width: int) -> list[str]:
    return textwrap.wrap(value, max(10, width), replace_whitespace=False) or [""]


def percent_text(value: float | None) -> str:
    if value is None:
        return "–"
    return f"{value:+.1f}%".replace(".", ",")


def bar_text(value: float, maximum: float, width: int) -> str:
    width = max(1, int(width))
    if maximum <= 0 or value <= 0:
        return ""
    filled = max(1, min(width, int(round((float(value) / float(maximum)) * width))))
    return "█" * filled


def sparkline(values: Iterable[float], width: int | None = None) -> str:
    blocks = "▁▂▃▄▅▆▇█"
    data = [max(0.0, float(value or 0)) for value in values]
    if width is not None and width > 0 and len(data) > width:
        compressed: list[float] = []
        for index in range(width):
            start = index * len(data) // width
            end = max(start + 1, (index + 1) * len(data) // width)
            compressed.append(max(data[start:end]))
        data = compressed
    if not data:
        return ""
    maximum = max(data)
    if maximum <= 0:
        return blocks[0] * len(data)
    return "".join(
        blocks[min(len(blocks) - 1, int(round(value / maximum * (len(blocks) - 1))))]
        for value in data
    )


def generate_html_report(database: Database, path: Path | None = None) -> Path:
    path = path or (DATA_DIR / "lidl-analitika.html")
    path = Path(path).expanduser()
    path.parent.mkdir(parents=True, exist_ok=True)

    stats = database.stats()
    months = database.monthly_spend(12)
    days = database.daily_spend(30)
    top_receipts = database.top_receipts(10)
    top_products = database.top_products(20)
    stores = database.store_stats(50)
    savings = database.savings()
    savings_months = database.monthly_savings(12)
    max_saving = max((row["total"] for row in savings_months), default=0.0) or 1.0
    max_month = max((float(row["total"]) for row in months), default=0.0) or 1.0
    max_day = max((float(row["total"]) for row in days), default=0.0) or 1.0

    esc = html.escape
    monthly_rows = "".join(
        f'<div class="bar-row"><span>{esc(str(row["month"]))}</span>'
        f'<div class="bar-track"><i style="width:{float(row["total"])/max_month*100:.2f}%"></i></div>'
        f'<b>{esc(money(row["total"]))}</b><small>{int(row["receipts"])} blokk</small></div>'
        for row in months
    )
    savings_rows = "".join(
        f'<div class="bar-row"><span>{esc(row["month"])}</span>'
        f'<div class="bar-track"><i style="width:{row["total"]/max_saving*100:.2f}%"></i></div>'
        f'<b>{esc(money(row["total"]))}</b><small></small></div>'
        for row in savings_months
    )
    daily_bars = "".join(
        f'<div class="day" title="{esc(str(row["day"]))}: {esc(money(row["total"]))}">'
        f'<i style="height:{max(2.0, float(row["total"])/max_day*120):.1f}px"></i>'
        f'<span>{esc(str(row["day"])[8:])}</span></div>'
        for row in days
    )
    receipt_rows = "".join(
        f"<tr><td>{esc(pretty_date(row['receipt_date']))}</td>"
        f"<td>{esc(str(row['store'] or '–'))}</td>"
        f"<td>{int(row['articles_count'] or 0)}</td>"
        f"<td class='num'>{esc(money(row['total_amount']))}</td></tr>"
        for row in top_receipts
    )
    product_rows = "".join(
        f"<tr><td>{esc(str(row['description'] or '–'))}</td>"
        f"<td class='num'>{int(row['receipt_count'] or 0)}</td>"
        f"<td class='num'>{float(row['quantity'] or 0):g}</td>"
        f"<td class='num'>{esc(money(row['spend']))}</td></tr>"
        for row in top_products
    )
    store_rows = "".join(
        f"<tr><td>{esc(str(row['store_name'] or '–'))}</td>"
        f"<td class='num'>{int(row['receipt_count'] or 0)}</td>"
        f"<td class='num'>{esc(money(row['average_receipt']))}</td>"
        f"<td class='num'>{esc(money(row['spend']))}</td></tr>"
        for row in stores
    )

    generated = dt.datetime.now().astimezone().strftime("%Y.%m.%d. %H:%M")
    change = esc(percent_text(stats["month_change_pct"]))
    document = f'''<!doctype html>
<html lang="hu">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Lidl analitika</title>
<style>
:root {{--bg:#0d1117;--card:#161b22;--text:#e6edf3;--muted:#8b949e;--line:#30363d;--accent:#2ea043;--accent2:#58a6ff}}
* {{box-sizing:border-box}}
body {{margin:0;background:var(--bg);color:var(--text);font:15px system-ui,sans-serif}}
main {{max-width:1200px;margin:auto;padding:28px}}
h1,h2 {{margin:.2em 0 .7em}}
.muted {{color:var(--muted)}}
.cards {{display:grid;grid-template-columns:repeat(auto-fit,minmax(190px,1fr));gap:12px;margin:20px 0}}
.card,.panel {{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:16px}}
.card b {{display:block;font-size:24px;margin-top:4px}}
.grid {{display:grid;grid-template-columns:repeat(auto-fit,minmax(430px,1fr));gap:16px}}
.bar-row {{display:grid;grid-template-columns:68px 1fr 105px 60px;gap:8px;align-items:center;margin:7px 0}}
.bar-track {{height:14px;background:#21262d;border-radius:99px;overflow:hidden}}
.bar-track i {{display:block;height:100%;background:var(--accent);border-radius:99px}}
.bar-row b,.bar-row small {{text-align:right}}
.daily {{height:155px;display:flex;gap:3px;align-items:flex-end;border-bottom:1px solid var(--line);padding-top:10px}}
.day {{flex:1;min-width:3px;text-align:center}}
.day i {{display:block;background:var(--accent2);min-height:2px;border-radius:3px 3px 0 0}}
.day span {{display:block;color:var(--muted);font-size:8px;margin-top:4px}}
table {{width:100%;border-collapse:collapse}}
th,td {{padding:8px;border-bottom:1px solid var(--line);text-align:left}}
th {{color:var(--muted)}}
.num {{text-align:right;white-space:nowrap}}
footer {{margin-top:24px;color:var(--muted)}}
@media(max-width:600px) {{main {{padding:14px}} .grid {{grid-template-columns:1fr}} .bar-row {{grid-template-columns:58px 1fr 90px}} .bar-row small {{display:none}}}}
</style>
</head>
<body><main>
<h1>Lidl költési analitika</h1>
<div class="muted">Helyi riport · generálva: {esc(generated)}</div>
<div class="cards">
<div class="card"><span>Összes költés</span><b>{esc(money(stats['spend_total']))}</b></div>
<div class="card"><span>{esc(stats['current_month'])}</span><b>{esc(money(stats['current_month_spend']))}</b><small class="muted">előző hónap azonos napjáig: {change}</small></div>
<div class="card"><span>Utolsó 30 nap</span><b>{esc(money(stats['last_30_days_spend']))}</b></div>
<div class="card"><span>Átlagos blokk</span><b>{esc(money(stats['average_receipt']))}</b></div>
<div class="card"><span>Összes kedvezmény</span><b>{esc(money(savings['total']))}</b><small class="muted">Lidl Plus: {esc(money(savings['plus']))}</small></div>
<div class="card"><span>Blokkok</span><b>{int(stats['receipts'])}</b><small class="muted">{int(stats['items'])} tétel</small></div>
</div>
<div class="grid">
<section class="panel"><h2>Havi költés · 12 hónap</h2>{monthly_rows}</section>
<section class="panel"><h2>Napi költés · 30 nap</h2><div class="daily">{daily_bars}</div><p class="muted">Összesen: {esc(money(stats['last_30_days_spend']))}</p></section>
<section class="panel"><h2>Megtakarítás · 12 hónap</h2>{savings_rows}<p class="muted">Összesen: Lidl Plus {esc(money(savings['plus']))} · egyéb kedvezmény és kupon {esc(money(savings['other']))}</p></section>
</div>
<section class="panel" style="margin-top:16px"><h2>Top 10 legdrágább blokk</h2><table><thead><tr><th>Dátum</th><th>Üzlet</th><th>Tétel</th><th class="num">Összeg</th></tr></thead><tbody>{receipt_rows}</tbody></table></section>
<section class="panel" style="margin-top:16px"><h2>Top 20 leggyakoribb termék</h2><table><thead><tr><th>Termék</th><th class="num">Blokk</th><th class="num">Menny.</th><th class="num">Összköltés</th></tr></thead><tbody>{product_rows}</tbody></table></section>
<section class="panel" style="margin-top:16px"><h2>Üzletek</h2><table><thead><tr><th>Üzlet</th><th class="num">Blokk</th><th class="num">Átlag</th><th class="num">Költés</th></tr></thead><tbody>{store_rows}</tbody></table></section>
<footer>Az adatok kizárólag a helyi SQLite indexből készültek. A riport nem tölt fel adatot sehova.</footer>
</main></body></html>'''
    path.touch(mode=0o600)
    path.chmod(0o600)
    path.write_text(document, encoding="utf-8")
    return path


def open_html_report(database: Database) -> Path:
    path = generate_html_report(database)
    print(f"HTML analitika elkészült: {path}")
    try:
        webbrowser.open(path.resolve().as_uri(), new=2)
    except Exception as error:
        print(f"A böngésző automatikus megnyitása nem sikerült: {error}")
    return path


class Tui:
    def __init__(self, database: Database) -> None:
        self.db = database
        self.query = ""
        self.results: list[sqlite3.Row] = []
        self.selected = 0
        self.offset = 0
        self.total = 0
        self.page_size = 10
        self.filters = SearchFilter()
        self.message = "Írj be keresést a / billentyűvel."

    def run(self) -> None:
        curses.wrapper(self._main)

    def _colors(self) -> None:
        if not curses.has_colors():
            return
        curses.start_color()
        curses.use_default_colors()
        curses.init_pair(1, curses.COLOR_BLUE, -1)
        curses.init_pair(2, curses.COLOR_YELLOW, -1)
        curses.init_pair(3, curses.COLOR_RED, -1)
        curses.init_pair(4, curses.COLOR_CYAN, -1)

    def _main(self, screen: Any) -> None:
        self._colors()
        curses.curs_set(0)
        screen.keypad(True)
        while True:
            self._draw(screen)
            key = screen.getch()
            if key in (ord("q"), ord("Q")):
                return
            if key == ord("/"):
                self._input_query(screen)
            elif key in (curses.KEY_DOWN, ord("j")):
                if self.results:
                    self.selected = min(len(self.results) - 1, self.selected + 1)
            elif key in (curses.KEY_UP, ord("k")):
                if self.results:
                    self.selected = max(0, self.selected - 1)
            elif key == curses.KEY_NPAGE and self.results:
                self.selected = min(len(self.results) - 1, self.selected + self.page_size)
            elif key == curses.KEY_PPAGE and self.results:
                self.selected = max(0, self.selected - self.page_size)
            elif key == curses.KEY_HOME:
                self.selected = 0
            elif key == curses.KEY_END and self.results:
                self.selected = len(self.results) - 1
            elif key in (10, 13, curses.KEY_ENTER):
                if self.results:
                    row = self.results[self.selected]
                    self._receipt_view(screen, row["receipt_id"], row["line_no"])
            elif key in (ord("f"), ord("F")):
                self._choose_filters(screen)
            elif key in (ord("p"), ord("P")) and self.results:
                self._price_view(screen, self.results[self.selected])
            elif key in (ord("e"), ord("E")):
                self._export_menu(screen)
            elif key in (ord("r"), curses.KEY_F5):
                self._external_action(screen, lambda: sync_index(self.db, full=False))
                self._refresh_results()
            elif key == ord("R"):
                if self._confirm(screen, "Teljes listaellenőrzést indítsak? A meglévő index megmarad."):
                    self._external_action(screen, lambda: sync_index(self.db, full=True))
                    self._refresh_results()
            elif key == ord("l"):
                self._receipt_list_view(screen)
            elif key == ord("L"):
                self._external_action(screen, open_login_page)
            elif key in (ord("o"), ord("O")) and self.results:
                receipt_id = self.results[self.selected]["receipt_id"]
                self._external_action(screen, lambda: open_online(receipt_id))
            elif key in (ord("s"), ord("S")):
                self._stats_popup(screen)
            elif key in (ord("a"), ord("A")):
                self._analytics_view(screen)
            elif key in (ord("D"),):
                if self._confirm(screen, "BIZTOSAN törlöd a teljes helyi blokkindexet?"):
                    self.db.clear_index()
                    self.query = ""
                    self.filters = SearchFilter()
                    self._refresh_results()
                    self.message = "A helyi index törölve."

    def _refresh_results(self) -> None:
        self.results = self.db.search(self.query, filters=self.filters)
        self.total = self.db.search_count(self.query, self.filters)
        self.selected = min(self.selected, max(0, len(self.results) - 1))
        self.offset = 0

    def _draw(self, screen: Any) -> None:
        screen.erase()
        height, width = screen.getmaxyx()
        if height < 18 or width < 72:
            screen.addstr(0, 0, "A terminál legyen legalább 72×18 karakteres.")
            screen.refresh()
            return
        stats = self.db.stats()
        title = f" {APP_NAME} · Linux V{APP_VERSION} "
        screen.attron(curses.A_BOLD | (curses.color_pair(1) if curses.has_colors() else 0))
        screen.addnstr(0, 0, title, width - 1)
        screen.attroff(curses.A_BOLD | (curses.color_pair(1) if curses.has_colors() else 0))
        screen.addnstr(
            1,
            0,
            f" {stats['receipts']} blokk · {stats['items']} tétel · {stats['distinct_items']} különböző · függő: {stats['pending']}",
            width - 1,
        )
        screen.addnstr(
            2,
            0,
            f" Összes költés: {money(stats['spend_total'])} · "
            f"{stats['current_month']}: {money(stats['current_month_spend'])} · "
            f"átlag blokk: {money(stats['average_receipt'])}",
            width - 1,
            curses.A_BOLD,
        )
        screen.addnstr(
            3,
            0,
            f" Előző hónap: {money(stats['previous_month_spend'])} · változás azonos napig: {percent_text(stats['month_change_pct'])} · "
            f"utolsó 30 nap: {money(stats['last_30_days_spend'])}",
            width - 1,
        )
        last = pretty_date(stats["last_refresh"]) if stats["last_refresh"] else "még nem volt"
        screen.addnstr(4, 0, f" Utolsó frissítés: {last}", width - 1)
        screen.hline(5, 0, curses.ACS_HLINE, width)
        screen.addnstr(6, 0, f" Keresés: {self.query or '—'}   Szűrő: {self.filters.describe()}", width - 1, curses.A_BOLD)
        shown = f" (az első {len(self.results)} látszik, szűkítsd a keresést)" if self.total > len(self.results) else ""
        screen.addnstr(7, 0, f" Találatok: {self.total}{shown}", width - 1)

        list_top = 9
        list_bottom = height - 5
        visible = max(1, list_bottom - list_top)
        self.page_size = visible
        if self.selected < self.offset:
            self.offset = self.selected
        elif self.selected >= self.offset + visible:
            self.offset = self.selected - visible + 1

        for display_row, result_index in enumerate(range(self.offset, min(len(self.results), self.offset + visible))):
            row = self.results[result_index]
            line = (
                f"{pretty_date(row['receipt_date'])[:10]} · "
                f"{row['description']} · {money(row['unit_price'])} · {row['store']}"
            )
            attr = curses.A_REVERSE if result_index == self.selected else curses.A_NORMAL
            screen.addnstr(list_top + display_row, 1, line, width - 3, attr)

        screen.hline(height - 4, 0, curses.ACS_HLINE, width)
        help_line = "/ keres · f szűrő · ENTER blokk · p ár · o online · l blokkok · A elemzés"
        screen.addnstr(height - 3, 0, help_line, width - 1)
        screen.addnstr(height - 2, 0, "r frissít · R teljes · L belépés · e mentés · s stat · D törlés · q vége", width - 1)
        screen.addnstr(height - 1, 0, " " + self.message, width - 1, curses.A_DIM)
        screen.refresh()

    def _input_query(self, screen: Any) -> None:
        height, width = screen.getmaxyx()
        prompt = "Keresés: "
        screen.move(height - 1, 0)
        screen.clrtoeol()
        screen.addstr(height - 1, 0, prompt)
        curses.echo()
        curses.curs_set(1)
        try:
            raw = screen.getstr(height - 1, len(prompt), max(1, width - len(prompt) - 2))
            self.query = raw.decode("utf-8", errors="replace").strip()
        finally:
            curses.noecho()
            curses.curs_set(0)
        self.selected = 0
        self._refresh_results()
        self.message = f"{self.total} találat."

    def _menu(self, screen: Any, title: str, options: list[str], selected: int = 0) -> int | None:
        """Görgethető választólista; None = mégse."""
        offset = 0
        while True:
            height, width = screen.getmaxyx()
            visible = max(1, min(len(options), height - 6))
            box_width = max(20, min(width - 4, max(len(title), 34, *(len(o) for o in options)) + 6))
            if height < 7 or width < 24:
                return None
            offset = min(max(offset, selected - visible + 1), selected)
            box = curses.newwin(visible + 4, box_width, (height - visible - 4) // 2, (width - box_width) // 2)
            box.keypad(True)
            box.box()
            box.addnstr(1, 2, title, box_width - 4, curses.A_BOLD)
            for row, index in enumerate(range(offset, min(len(options), offset + visible))):
                attr = curses.A_REVERSE if index == selected else curses.A_NORMAL
                box.addnstr(2 + row, 2, options[index].ljust(box_width - 4), box_width - 4, attr)
            box.addnstr(visible + 2, 2, "↑↓ · ENTER választ · q mégse", box_width - 4, curses.A_DIM)
            box.refresh()
            key = box.getch()
            if key in (ord("q"), ord("Q"), 27):
                return None
            if key in (10, 13, curses.KEY_ENTER):
                return selected
            if key in (curses.KEY_DOWN, ord("j")):
                selected = min(len(options) - 1, selected + 1)
            elif key in (curses.KEY_UP, ord("k")):
                selected = max(0, selected - 1)
            elif key == curses.KEY_RESIZE:
                screen.erase()
                screen.refresh()

    def _choose_filters(self, screen: Any) -> None:
        periods = [SearchFilter()] + [SearchFilter(months=m) for m in (1, 3, 6)]
        periods += [SearchFilter(year=year) for year in self.db.years()]
        labels = ["Minden időszak"] + [p.describe().capitalize() for p in periods[1:]]
        current = SearchFilter(self.filters.months, self.filters.year)
        chosen = self._menu(screen, "Időszak", labels, periods.index(current) if current in periods else 0)
        if chosen is None:
            return
        self._draw(screen)
        stores = [""] + self.db.stores()
        store = self._menu(screen, "Üzlet", ["Minden üzlet"] + stores[1:],
                           stores.index(self.filters.store) if self.filters.store in stores else 0)
        if store is None:
            return
        self.filters = SearchFilter(periods[chosen].months, periods[chosen].year, stores[store])
        self.selected = 0
        self._refresh_results()
        self.message = f"Szűrő: {self.filters.describe()}."

    def _export_menu(self, screen: Any) -> None:
        choice = self._menu(screen, "Mentés és export",
                            ["Biztonsági mentés készítése", "Tételek exportálása CSV-be"])
        if choice is None:
            return
        try:
            if choice == 0:
                self.message = f"Mentés kész: {self.db.backup()}"
            else:
                path, count = self.db.export_csv()
                self.message = f"{count} tétel exportálva: {path}"
        except (OSError, ValueError, sqlite3.Error) as error:
            self.message = f"HIBA: {error}"

    def _price_view(self, screen: Any, item: sqlite3.Row) -> None:
        rows = self.db.price_history(item["article_id"] or "", item["normalized"])
        newest = list(reversed(rows))
        top = 0
        while True:
            screen.erase()
            height, width = screen.getmaxyx()
            if height < 12 or width < 40:
                screen.addnstr(0, 0, "Túl kicsi a terminál.", max(1, width - 1))
                screen.refresh()
                if screen.getch() in (ord("q"), ord("Q"), 27):
                    return
                continue
            screen.addnstr(0, 0, f" Ártörténet · {item['description']} · {len(rows)} vásárlás ", width - 1, curses.A_BOLD)
            for index, part in enumerate(price_summary(rows).split(" · ")):
                screen.addnstr(1 + index // 2, 1 + (index % 2) * (width // 2), part, width // 2 - 2)
            paid = [row["paid"] for row in rows]
            # A legalacsonyabb árhoz viszonyítva, különben a kis árváltozás nem látszana.
            screen.addnstr(3, 1, "Trend: " + sparkline([p - min(paid) for p in paid], width - 12), width - 3)
            screen.hline(4, 0, curses.ACS_HLINE, width)
            visible = height - 7
            top = min(top, max(0, len(newest) - visible))
            for index, row in enumerate(newest[top : top + visible]):
                extra = f" (polci: {money(row['shelf'])})" if row["discount"] else ""
                line = f"{pretty_date(row['receipt_date'])[:10]}  {money(row['paid']):>12}{extra}  ×{row['quantity']:g}  {row['store']}"
                screen.addnstr(5 + index, 1, line, width - 3)
            screen.hline(height - 2, 0, curses.ACS_HLINE, width)
            screen.addnstr(height - 1, 0, "Fizetett egységár, kedvezménnyel · ↑↓/PgUp/PgDn · q vissza", width - 1)
            screen.refresh()
            key = screen.getch()
            if key in (ord("q"), ord("Q"), 27, curses.KEY_LEFT):
                return
            if key in (curses.KEY_DOWN, ord("j")):
                top += 1
            elif key in (curses.KEY_UP, ord("k")):
                top = max(0, top - 1)
            elif key == curses.KEY_NPAGE:
                top += visible
            elif key == curses.KEY_PPAGE:
                top = max(0, top - visible)

    def _external_action(self, screen: Any, action: Any) -> None:
        # Ctrl+C esetén is mindig állítsuk helyre a curses terminált.
        # A háttérben megnyitott Firefox-lap ettől még futhat; az index biztonságban marad.
        suspended = False
        interrupted = False
        try:
            curses.def_prog_mode()
            curses.endwin()
            suspended = True
            try:
                action()
            except KeyboardInterrupt:
                interrupted = True
                print("\nMűvelet megszakítva (Ctrl+C)." + (
                    " A Firefox-lap még dolgozhat; új szinkron előtt várd meg, amíg befejezi." if USE_FIREFOX else ""
                ), flush=True)
            except Exception as error:
                print(f"\nHIBA: {error}", file=sys.stderr, flush=True)
            if not interrupted:
                print("\n3 másodperc múlva visszatérek a TUI-hoz…", flush=True)
                time.sleep(3)
        finally:
            if suspended:
                try:
                    curses.reset_prog_mode()
                    curses.curs_set(0)
                    screen.clear()
                except curses.error:
                    # Ha a terminál közben bezárult, a kilépést ne nyomja el
                    # egy másodlagos curses-hiba.
                    pass


    def _confirm(self, screen: Any, question: str) -> bool:
        height, width = screen.getmaxyx()
        box_width = min(width - 4, max(50, len(question) + 6))
        box = curses.newwin(5, box_width, max(0, (height - 5) // 2), max(0, (width - box_width) // 2))
        box.box()
        box.addnstr(1, 2, question, box_width - 4)
        box.addstr(3, 2, "i = igen, bármi más = nem")
        box.refresh()
        return box.getch() in (ord("i"), ord("I"))

    def _stats_popup(self, screen: Any) -> None:
        stats = self.db.stats()
        lines = [
            "STATISZTIKA",
            f"Indexelt blokkok: {stats['receipts']}",
            f"Terméktételek: {stats['items']}",
            f"Különböző termékek: {stats['distinct_items']}",
            f"Összes költés: {money(stats['spend_total'])}",
            f"Aktuális hónap: {money(stats['current_month_spend'])}",
            f"Előző hónap: {money(stats['previous_month_spend'])}",
            f"Változás az előző hónap azonos napjáig: {percent_text(stats['month_change_pct'])}",
            f"Utolsó 30 nap: {money(stats['last_30_days_spend'])}",
            f"Átlagos blokk: {money(stats['average_receipt'])}",
            f"Összes kedvezmény: {money(stats['savings_total'])}",
            f"Függő/hibás blokkok: {stats['pending']}",
            f"Teljes lista elkészült: {'igen' if stats['full_sync_complete'] else 'nem'}",
            f"Utolsó frissítés: {pretty_date(stats['last_refresh']) if stats['last_refresh'] else '–'}",
            "",
            "A = részletes analitika · Bezárás: bármely más billentyű",
        ]
        height, width = screen.getmaxyx()
        box_width = min(width - 4, 72)
        box_height = min(height - 2, len(lines) + 4)
        box = curses.newwin(box_height, box_width, (height - box_height) // 2, (width - box_width) // 2)
        box.box()
        for index, line in enumerate(lines[: box_height - 2], start=1):
            box.addnstr(index, 2, line, box_width - 4, curses.A_BOLD if index == 1 else curses.A_NORMAL)
        box.refresh()
        key = box.getch()
        if key in (ord("a"), ord("A")):
            self._analytics_view(screen)

    def _analytics_view(self, screen: Any) -> None:
        page = 0
        titles = ["Havi költés", "Napi trend", "Top blokkok", "Top termékek", "Üzletek", "Megtakarítás"]
        while True:
            screen.erase()
            height, width = screen.getmaxyx()
            if height < 16 or width < 72:
                screen.addstr(0, 0, "Az analitikához legalább 72×16 karakteres terminál kell.")
                screen.refresh()
                if screen.getch() in (ord("q"), ord("Q"), 27):
                    return
                continue

            stats = self.db.stats()
            header = f" Lidl analitika · {page + 1}/{len(titles)} · {titles[page]} "
            screen.addnstr(0, 0, header, width - 1, curses.A_BOLD)
            screen.addnstr(
                1,
                0,
                f" Összes: {money(stats['spend_total'])} · hónap: {money(stats['current_month_spend'])} · "
                f"30 nap: {money(stats['last_30_days_spend'])} · átlag: {money(stats['average_receipt'])}",
                width - 1,
            )
            screen.hline(2, 0, curses.ACS_HLINE, width)
            content_top = 3
            content_bottom = height - 3
            visible = max(1, content_bottom - content_top)

            lines: list[str] = []
            if page == 0:
                rows = self.db.monthly_spend(12)
                maximum = max((float(row["total"]) for row in rows), default=0.0)
                bar_width = max(8, width - 38)
                for row in rows:
                    lines.append(
                        f"{row['month']} {bar_text(row['total'], maximum, bar_width):<{bar_width}} "
                        f"{money(row['total']):>14}  {row['receipts']:>3} blokk"
                    )
            elif page == 1:
                rows = self.db.daily_spend(30)
                values = [float(row["total"]) for row in rows]
                lines.append("30 nap  " + sparkline(values, max(10, width - 10)))
                active = sum(1 for value in values if value > 0)
                lines.append(f"Aktív vásárlási napok: {active} / 30 · összesen: {money(sum(values))}")
                lines.append("")
                maximum = max(values, default=0.0)
                bar_width = max(8, width - 35)
                nonzero = [row for row in rows if float(row["total"]) > 0]
                for row in nonzero[-max(1, visible - 3):]:
                    lines.append(
                        f"{row['day']} {bar_text(row['total'], maximum, bar_width):<{bar_width}} {money(row['total']):>14}"
                    )
                if not nonzero:
                    lines.append("Nincs költés az utolsó 30 napban.")
            elif page == 2:
                for index, row in enumerate(self.db.top_receipts(10), start=1):
                    lines.append(
                        f"{index:>2}. {pretty_date(row['receipt_date'])[:10]} · {money(row['total_amount']):>14} · "
                        f"{int(row['articles_count'] or 0):>3} tétel · {row['store'] or '–'}"
                    )
            elif page == 3:
                for index, row in enumerate(self.db.top_products(20), start=1):
                    desc = str(row["description"] or "–")
                    suffix = (
                        f" · {int(row['receipt_count'] or 0)} blokk · "
                        f"menny. {float(row['quantity'] or 0):g} · {money(row['spend'])}"
                    )
                    room = max(8, width - len(suffix) - 6)
                    lines.append(f"{index:>2}. {desc[:room]}{suffix}")
            elif page == 5:
                savings = self.db.savings()
                lines.append(
                    f"Összesen: {money(savings['total'])} · Lidl Plus: {money(savings['plus'])} · "
                    f"egyéb kedvezmény, kupon: {money(savings['other'])}"
                )
                lines.append("")
                months = self.db.monthly_savings(12)
                maximum = max(row["total"] for row in months)
                bar_width = max(8, width - 28)
                for row in months:
                    lines.append(
                        f"{row['month']} {bar_text(row['total'], maximum, bar_width):<{bar_width}} {money(row['total']):>14}"
                    )
            else:
                for index, row in enumerate(self.db.store_stats(50), start=1):
                    lines.append(
                        f"{index:>2}. {row['store_name']} · {int(row['receipt_count'] or 0)} blokk · "
                        f"átlag {money(row['average_receipt'])} · összesen {money(row['spend'])}"
                    )

            if not lines:
                lines = ["Nincs megjeleníthető adat."]
            for row_index, line in enumerate(lines[:visible], start=content_top):
                screen.addnstr(row_index, 1, line, width - 3)

            screen.hline(height - 3, 0, curses.ACS_HLINE, width)
            screen.addnstr(height - 2, 0, "←/→ lap · 1-6 közvetlen · H HTML riport · q vissza", width - 1)
            screen.addnstr(height - 1, 0, " 1 havi · 2 napi · 3 top blokkok · 4 top termékek · 5 üzletek · 6 megtakarítás", width - 1, curses.A_DIM)
            screen.refresh()

            key = screen.getch()
            if key in (ord("q"), ord("Q"), 27):
                return
            if key in (curses.KEY_RIGHT, ord("l")):
                page = (page + 1) % len(titles)
            elif key in (curses.KEY_LEFT, ord("j")):
                page = (page - 1) % len(titles)
            elif key in (ord("1"), ord("2"), ord("3"), ord("4"), ord("5"), ord("6")):
                page = int(chr(key)) - 1
            elif key in (ord("h"), ord("H")):
                self._external_action(screen, lambda: open_html_report(self.db))

    def _receipt_list_view(self, screen: Any) -> None:
        receipts = self.db.receipts()
        if not receipts:
            self.message = "Nincs letöltött blokk."
            return

        selected = 0
        offset = 0
        while True:
            screen.erase()
            height, width = screen.getmaxyx()
            screen.addnstr(0, 0, f" Letöltött Lidl blokkok · {len(receipts)} db ", width - 1, curses.A_BOLD)
            screen.hline(1, 0, curses.ACS_HLINE, width)

            list_top = 2
            list_bottom = height - 2
            visible = max(1, list_bottom - list_top)
            if selected < offset:
                offset = selected
            elif selected >= offset + visible:
                offset = selected - visible + 1

            for display_row, receipt_index in enumerate(
                range(offset, min(len(receipts), offset + visible))
            ):
                row = receipts[receipt_index]
                date_text = pretty_date(row["receipt_date"])
                count_text = f"{row['articles_count']} tétel" if row["articles_count"] is not None else "– tétel"
                line = (
                    f"{date_text} · {money(row['total_amount'])} · "
                    f"{count_text} · {row['store'] or '–'}"
                )
                attr = curses.A_REVERSE if receipt_index == selected else curses.A_NORMAL
                screen.addnstr(list_top + display_row, 1, line, width - 3, attr)

            screen.hline(height - 2, 0, curses.ACS_HLINE, width)
            screen.addnstr(
                height - 1,
                0,
                "↑↓/PgUp/PgDn · ENTER blokk · o online · q vissza",
                width - 1,
            )
            screen.refresh()

            key = screen.getch()
            if key in (ord("q"), ord("Q"), 27, curses.KEY_LEFT):
                return
            if key in (curses.KEY_DOWN, ord("j")):
                selected = min(len(receipts) - 1, selected + 1)
            elif key in (curses.KEY_UP, ord("k")):
                selected = max(0, selected - 1)
            elif key == curses.KEY_NPAGE:
                selected = min(len(receipts) - 1, selected + visible)
            elif key == curses.KEY_PPAGE:
                selected = max(0, selected - visible)
            elif key in (10, 13, curses.KEY_ENTER):
                self._receipt_view(screen, receipts[selected]["id"])
            elif key in (ord("o"), ord("O")):
                self._external_action(screen, lambda: open_online(receipts[selected]["id"]))

    def _receipt_view(self, screen: Any, receipt_id: str, line_no: int | None = None) -> None:
        receipt = self.db.receipt(receipt_id)
        if not receipt:
            self.message = "A blokk nem található."
            return
        lines, marked = receipt_view_lines(receipt["receipt_html"] or "", line_no)
        lines = lines or ["A blokk üres."]
        # A keresett tétel a képernyő közepére kerül.
        body = max(1, screen.getmaxyx()[0] - 4)
        top = max(0, min(min(marked) - body // 2, len(lines) - body)) if marked else 0
        while True:
            screen.erase()
            height, width = screen.getmaxyx()
            header = f" Lidl blokk · {pretty_date(receipt['receipt_date'])} · {receipt['store']} · {money(receipt['total_amount'])} "
            screen.addnstr(0, 0, header, width - 1, curses.A_BOLD)
            screen.hline(1, 0, curses.ACS_HLINE, width)
            visible = height - 4
            for row_index, line in enumerate(lines[top : top + visible], start=2):
                attr = curses.A_REVERSE | curses.A_BOLD if top + row_index - 2 in marked else curses.A_NORMAL
                screen.addnstr(row_index, 0, line, width - 1, attr)
            screen.hline(height - 2, 0, curses.ACS_HLINE, width)
            screen.addnstr(height - 1, 0, "↑↓/PgUp/PgDn görget · o online megnyitás · q vissza", width - 1)
            screen.refresh()
            key = screen.getch()
            if key in (ord("q"), ord("Q"), ord("b"), ord("B"), 27, curses.KEY_LEFT):
                return
            if key in (curses.KEY_DOWN, ord("j")):
                top = min(max(0, len(lines) - visible), top + 1)
            elif key in (curses.KEY_UP, ord("k")):
                top = max(0, top - 1)
            elif key == curses.KEY_NPAGE:
                top = min(max(0, len(lines) - visible), top + visible)
            elif key == curses.KEY_PPAGE:
                top = max(0, top - visible)
            elif key in (ord("o"), ord("O")):
                self._external_action(screen, lambda: open_online(receipt_id))


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=APP_NAME)
    parser.add_argument("--login", action="store_true", help="Belépés a Lidl-fiókba, külön ablakban")
    parser.add_argument("--login-window", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--logout", action="store_true", help="A mentett Lidl-belépés törlése erről a gépről")
    parser.add_argument("--session-status", action="store_true", help="Érvényes-e még a Lidl-belépés")
    parser.add_argument("--firefox", action="store_true", help="Tartalék út: belépés és letöltés a v3 Firefox-kiegészítővel")
    parser.add_argument("--sync", action="store_true", help="Inkrementális frissítés")
    parser.add_argument("--full-sync", action="store_true", help="Teljes listaellenőrzés")
    parser.add_argument("--search", metavar="SZÖVEG", help="Nem interaktív keresés")
    parser.add_argument("--price-history", metavar="SZÖVEG", help="Az egyező termékek ártörténete")
    period = parser.add_mutually_exclusive_group()
    period.add_argument("--months", type=int, choices=range(1, 121), default=0, metavar="N", help="Keresés csak az utolsó N hónapban")
    period.add_argument("--year", default="", metavar="ÉÉÉÉ", help="Keresés csak az adott évben")
    parser.add_argument("--store", default="", metavar="ÜZLET", help="Keresés csak az üzletben; a név részlete is elég")
    parser.add_argument("--backup", nargs="?", const="", metavar="FÁJL", help="Biztonsági mentés készítése")
    parser.add_argument("--restore", metavar="FÁJL", help="Index visszaállítása mentésből")
    parser.add_argument("--export-csv", nargs="?", const="", metavar="FÁJL", help="Minden tétel exportálása CSV-be")
    parser.add_argument("--stats", action="store_true", help="Statisztika kiírása")
    parser.add_argument("--report", action="store_true", help="HTML költési riport készítése és megnyitása")
    parser.add_argument("--clear-index", action="store_true", help="Helyi index törlése")
    parser.add_argument("--browser-info", action="store_true", help="v3 Firefox/Native Messaging bridge állapota")
    parser.add_argument("--extension-path", action="store_true", help="A v3 Firefox extension manifest útvonalának kiírása")
    return parser


def main() -> int:
    global USE_FIREFOX
    args = build_parser().parse_args()
    if args.login_window:
        return run_login_window()
    if args.logout:
        logout()
        return 0
    USE_FIREFOX = USE_FIREFOX or args.firefox
    database = Database()
    try:
        if args.browser_info:
            print_firefox_info()
            return 0
        if args.extension_path:
            print(Path.home() / ".local/share/lidl-blokkkereso-v3/extension/manifest.json")
            return 0
        if args.login:
            open_login_page()
            return 0
        if args.session_status:
            return 0 if session_status() else 1
        if args.sync:
            sync_index(database, full=False)
            return 0
        if args.full_sync:
            sync_index(database, full=True)
            return 0
        if args.clear_index:
            answer = input("BIZTOSAN törlöd a helyi blokkindexet? Írd be: TORLES\n> ")
            if answer == "TORLES":
                database.clear_index()
                print("A helyi index törölve.")
            return 0
        if args.stats:
            print(json.dumps(database.stats(), ensure_ascii=False, indent=2))
            return 0
        if args.report:
            open_html_report(database)
            return 0
        if args.backup is not None:
            print(f"Mentés kész: {database.backup(Path(args.backup) if args.backup else None)}")
            return 0
        if args.export_csv is not None:
            path, count = database.export_csv(Path(args.export_csv) if args.export_csv else None)
            print(f"{count} tétel exportálva: {path}")
            return 0
        if args.restore:
            answer = input("A jelenlegi index lecserélődik a mentésre. Írd be: VISSZAALLIT\n> ")
            if answer == "VISSZAALLIT":
                safety = database.restore(Path(args.restore))
                stats = database.stats()
                print(f"Visszaállítva: {stats['receipts']} blokk, {stats['items']} tétel.")
                print(f"Az előző index mentése: {safety}")
            return 0
        filters = SearchFilter()
        if args.search is not None or args.price_history is not None:
            store = args.store
            if store:
                matches = [name for name in database.stores() if normalize(store) in normalize(name)]
                exact = [name for name in matches if normalize(store) == normalize(name)]
                matches = exact or matches
                if len(matches) != 1:
                    print("Nincs ilyen üzlet." if not matches else "Több üzlet is egyezik:\n  " + "\n  ".join(matches),
                          file=sys.stderr)
                    return 2
                store = matches[0]
            filters = SearchFilter(args.months, args.year, store)
        if args.price_history is not None:
            print_price_history(database, args.price_history, filters)
            return 0
        if args.search is not None:
            rows = database.search(args.search, filters=filters)
            for row in rows:
                print(
                    f"{pretty_date(row['receipt_date'])}\t{row['description']}\t"
                    f"{money(row['unit_price'])}\t{row['store']}\t{row['receipt_id']}"
                )
            total = database.search_count(args.search, filters)
            if total > len(rows):
                print(f"{total} találatból az első {len(rows)} látszik.", file=sys.stderr)
            return 0
        if not sys.stdin.isatty() or not sys.stdout.isatty():
            print("A TUI-hoz terminál szükséges. Használható: --sync, --full-sync, --search, --stats, --report, --login, --session-status, --browser-info")
            return 2
        try:
            Tui(database).run()
        except KeyboardInterrupt:
            print("\nKilépés (Ctrl+C).")
        return 0
    except KeyboardInterrupt:
        print("\nMűvelet megszakítva (Ctrl+C).", file=sys.stderr)
        return 130
    except (OSError, ValueError, sqlite3.Error, BrowserBridgeError, LidlConnectionError) as error:
        print(f"HIBA: {error}", file=sys.stderr)
        return 1
    finally:
        database.close()


if __name__ == "__main__":
    raise SystemExit(main())

__LIDL_PYTHON_APP_END__
__LIDL_PYTHON_PAYLOAD__
