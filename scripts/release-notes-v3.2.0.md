# Lidl blokkkereső v3.2.0

Javítások:

- Félbeszakadt listaletöltés után többé nem maradnak ki végleg a régebbi blokkok: a következő frissítés végignézi a teljes listát. A frissítés utáni első szinkron emiatt egyszer minden listaoldalt átnéz.
- Ékezetes üzletnévre és a kiírt dátumformára (`2026.11.15.`, `2026.11`) is lehet keresni.
- A havi változás az előző hónap azonos napjáig tartó költéséhez hasonlít, nem a teljes hónaphoz.
- A termékenkénti költés levonja a kedvezményeket, és helyesen kezeli a sztornózott tételeket.
- Az idézőjellel kezdődő nevű termékek (pl. `"MILBONA" GOUDA`) már bekerülnek az indexbe.

Újdonságok:

- `p`: a kijelölt termék ártörténete (legolcsóbb, legdrágább, legutóbbi, átlag, trend) a ténylegesen fizetett egységárral; parancssorból `--price-history`.
- Megtakarítás oldal az analitikában (`A`, majd `6`) és a HTML riportban: Lidl Plus és egyéb kedvezmények havonta.
- `f`: szűrés időszakra és üzletre; parancssorból `--months`, `--year`, `--store`.
- A találatból megnyitott blokk a keresett tételhez ugrik, és kiemeli azt.
- `e`: biztonsági mentés és CSV-export; parancssorból `--backup`, `--restore`, `--export-csv`.
- `PgUp` / `PgDn` / `Home` / `End` a találati listában, és jelzés, ha 300-nál több a találat.

Technikai:

- Az első indítás a már letöltött blokkokat egyszer újraolvassa a helyi adatbázisból, hálózat nélkül. Új `discounts` tábla.
- Az adatbázis, a mentések, az exportok és a riport csak a saját felhasználónak olvasható (0600).
- A Firefox-kiegészítő változatlanul a Mozilla által aláírt v3.0.0.

