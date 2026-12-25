# Security

## Ne tölts fel nyilvánosan

- `~/.local/share/lidl-blokkkereso/lidl_receipts.sqlite3`
- `~/.local/share/lidl-blokkkereso/session.json` (hozzáférést ad a Lidl-fiókhoz)
- nyers digitális nyugtákat
- Firefox cookie-kat vagy teljes Firefox-profilt
- Lidl-felhasználónevet vagy jelszót
- személyes vásárlási adatot tartalmazó debug naplót

## Hitelesítés

A 4.0 a Lidl belépési sütijeit 0600 jogosultságú fájlban tárolja, jelszót nem. Átirányítást csak titkosított `lidl.hu` és `lidl.com` címre követ.

A tartalékként megmaradt v3-as út nem tárol Lidl-jelszót és nem másolja a Firefox `cookies.sqlite` adatbázisát. A Lidl API-kéréseket a Mozilla által aláírt Firefox WebExtension indítja a felhasználó saját, bejelentkezett Firefox-munkamenetéből.

## Native Messaging

Native host: `hu.lidl.blokkkereso`

Engedélyezett extension ID: `lidl-blokkkereso-v3@rambo-junior`

A kommunikáció Firefox Native Messaginggel történik; a program nem nyit localhost TCP-portot.
