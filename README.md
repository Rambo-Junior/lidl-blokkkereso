# Lidl blokk- és termékkereső – Linux

> Jelenleg kizárólag a Lidl Magyarországot támogatja.

Nem hivatalos, közösségi Linux TUI a saját Lidl digitális nyugták helyi indexeléséhez, kereséséhez és költési elemzéséhez. A projekt nem áll kapcsolatban a Lidl-lel.

## Működés

```text
belépés a Lidl saját oldalán, külön ablakban (WebKitGTK)
      ↓
közvetlen lekérés a Lidl API-ból
      ↓
SQLite index + TUI + analitika + helyi HTML riport
```

Nincs böngésző-kiegészítő, Playwright, jelszótárolás, localhost webszerver és telemetria. A belépés sütijei a `~/.local/share/lidl-blokkkereso/session.json` fájlban maradnak, amelyet csak a saját felhasználó olvashat. Aki ezt a fájlt megszerzi, beléphet a Lidl-fiókba, ezért ne add tovább. Törlése: `lidl-blokkkereso --logout`.

## Követelmények

- Linux
- WebKitGTK a belépőablakhoz
- Python 3
- `curl` és `unzip`
- Lidl Magyarország fiók digitális nyugtákkal

Debian / Ubuntu / Linux Mint:

```bash
sudo apt install python3 python3-gi gir1.2-webkit2-4.1 curl unzip
```

## Telepítés vagy frissítés GitHub Release-ből

```bash
TMP="$(mktemp -d)" && (cd "$TMP" && curl -fLO https://github.com/Rambo-Junior/lidl-blokkkereso/releases/download/v4.0.1/lidl-blokkkereso-v4.0.1-linux.zip && curl -fLO https://github.com/Rambo-Junior/lidl-blokkkereso/releases/download/v4.0.1/SHA256SUMS && grep 'lidl-blokkkereso-v4.0.1-linux.zip' SHA256SUMS | sha256sum -c - && unzip -q lidl-blokkkereso-v4.0.1-linux.zip && cd lidl-blokkkereso-v4.0.1 && ./install.sh) && rm -rf "$TMP" && hash -r && lidl-blokkkereso --version
```

Letöltött forrásból: `./install.sh`. Az első frissítéskor megnyílik a Lidl belépőablaka.

## Főképernyő

A program a kereső fölött már pénzügyi összesítést is mutat:

- összes költés;
- aktuális hónap költése;
- előző hónap, és a változás az előző hónap azonos napjáig tartó költéséhez képest;
- utolsó 30 nap költése;
- átlagos blokkérték.

Az összesítés a már helyben indexelt, pozitív végösszegű blokkokból készül.

## Analitika TUI

Nyomd meg az `A` billentyűt. Hat oldal érhető el:

1. utolsó 12 hónap költése Unicode oszlopdiagrammal;
2. utolsó 30 nap napi trendje sparkline-nal;
3. top 10 legdrágább blokk;
4. top 20 leggyakoribb termék;
5. üzletenkénti blokkszám, átlagos blokkérték és összköltés;
6. Lidl Plus és egyéb kedvezmények havonta.

Az analitika nézetben `←/→` vagy `1-6` vált oldalt, `H` elkészíti és megnyitja a helyi HTML riportot, `q` visszalép.

## HTML riport

CLI-ből:

```bash
lidl-blokkkereso --report
```

A riport alapértelmezett helye:

```text
~/.local/share/lidl-blokkkereso/lidl-analitika.html
```

A HTML önálló, külső JavaScript/CDN nélkül működik, és tartalmazza az összesítő kártyákat, havi és napi grafikonokat, top blokkokat, top termékeket és üzletstatisztikát. A riport helyben készül; a program nem tölt fel vásárlási adatot sehova.

## TUI billentyűk

- `/` keresés
- `↑` / `↓` navigálás
- `PgUp` / `PgDn` / `Home` / `End` lapozás
- `Enter` blokk megnyitása, a keresett tétel kiemelésével
- `f` szűrés időszakra és üzletre
- `p` a kijelölt termék ártörténete
- `e` biztonsági mentés vagy CSV-export
- `r` inkrementális frissítés
- `R` teljes listaellenőrzés
- `l` blokkok listája
- `L` belépés a Lidl-fiókba, külön ablakban (csak ha szükséges)
- `o` blokk megnyitása online
- `s` gyors statisztika
- `A` részletes analitika
- `D` helyi index törlése
- `q` kilépés / vissza

## CLI

```bash
lidl-blokkkereso --version
lidl-blokkkereso --session-status
lidl-blokkkereso --sync
lidl-blokkkereso --full-sync
lidl-blokkkereso --search "camembert"
lidl-blokkkereso --search "tej" --months 3 --store "győr"
lidl-blokkkereso --search "tej" --year 2025
lidl-blokkkereso --price-history "camembert"
lidl-blokkkereso --backup
lidl-blokkkereso --restore mentes.sqlite3
lidl-blokkkereso --export-csv
lidl-blokkkereso --stats
lidl-blokkkereso --report
lidl-blokkkereso --login
lidl-blokkkereso --logout
lidl-blokkkereso --clear-index
```

## Tartalék: a v3-as Firefox-kiegészítő

Ha a közvetlen letöltés nem működne, az `install-v3.sh` telepíti a korábbi megoldást, amely a `lidl-blokkkereso --firefox --sync` paranccsal vagy a `LIDL_TRANSPORT=firefox` beállítással használható.

A v3.0.2-ben bevezetett automatikus retry megmaradt. Ha az első Firefox-triggerre 30 másodpercig egyetlen extension-válasz sem érkezik, a program egyszer új `runId`-val megismétli az indítást. Diagnosztikai célból kikapcsolható:

```bash
LIDL_V3_STARTUP_RETRIES=0 lidl-blokkkereso --firefox --sync
```

Helyi adatkönyvtár: `~/.local/share/lidl-blokkkereso/`

Adatvédelem: [PRIVACY.md](PRIVACY.md)
Biztonság: [SECURITY.md](SECURITY.md)
Licenc: MIT
