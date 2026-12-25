#!/usr/bin/env bash
# A 4.x telepítője. Firefox és kiegészítő nem kell hozzá.
# A tartalék Firefoxos úthoz (--firefox) az install-v3.sh is lefuttatható.
set -Eeuo pipefail
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TARGET="$HOME/.local/bin/lidl-blokkkereso"
mkdir -p "$HOME/.local/bin"
if [[ -e "$TARGET" ]] && ! cmp -s "$HERE/lidl-blokkkereso.sh" "$TARGET"; then
  OLD="$("$TARGET" --version 2>/dev/null | awk '{print $NF}' || true)"
  BACKUP="$TARGET.v${OLD:-ismeretlen}-backup"
  if [[ ! -e "$BACKUP" ]]; then cp -a "$TARGET" "$BACKUP"; echo "Előző verzió mentve: $BACKUP"; fi
fi
install -m 755 "$HERE/lidl-blokkkereso.sh" "$TARGET"
"$TARGET" --version
if ! python3 -c 'import gi; gi.require_version("Gtk", "3.0"); gi.require_version("WebKit2", "4.1")' 2>/dev/null; then
  echo "A belépőablakhoz hiányzik egy csomag: sudo apt install python3-gi gir1.2-webkit2-4.1"
fi
