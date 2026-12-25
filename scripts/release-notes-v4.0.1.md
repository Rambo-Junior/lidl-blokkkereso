# Lidl blokkkereső v4.0.1

- Nem kell többé Firefox és böngésző-kiegészítő: a belépés (`L`) saját ablakban történik, a frissítés közvetlenül a terminálból tölt le.
- A program a félóránként lejáró belépést jelszó nélkül, magától megújítja. Jelszót nem lát és nem tárol.
- A belépés sütijei a `session.json` fájlba kerülnek, amelyet csak a saját felhasználó olvashat. Ez hozzáférést ad a Lidl-fiókhoz, ezért ne add tovább. Törlése: `lidl-blokkkereso --logout`.
- Az `L` érvényes belépésnél nem nyit ablakot, csak jelzi, hogy be vagy lépve.
- Minden letöltött blokk azonnal elmentődik, ezért megszakításkor sem vész el.
- Új telepítő: `install.sh`. A belépőablakhoz `python3-gi` és `gir1.2-webkit2-4.1` szükséges.
- A korábbi Firefoxos út tartalékként megmaradt (`--firefox`), a kiegészítő változatlanul a Mozilla által aláírt v3.0.0.
