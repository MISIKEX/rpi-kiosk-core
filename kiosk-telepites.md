# KIOSK mód telepítése

Normál felhasználóként futtasd az alábbi parancsot. A telepítő csak a szükséges műveleteknél kér `sudo` jogosultságot.

A telepítő minden futáskor újra beállítja a `cmdline.txt` kijelző- és splash-paramétereit. A korábbi `video=` értékek törlődnek, a `splash` és a `plymouth.ignore-serial-consoles` pedig csak bekapcsolt splash esetén kerül vissza. Egyedi kijelzőmód esetén a telepítés előtt jegyezd fel a jelenlegi értékeket. A további bootmódosításokat a [kezelt konfigurációk leírása](docs/ARCHITECTURE.md#kezelt-konfigurációk) részletezi.

```bash
tmpdir="$(mktemp -d)" && (
  set -e
  trap 'cd ~; rm -rf "$tmpdir"' EXIT

  echo "TEMP mappa: $tmpdir"
  git clone --depth 1 https://github.com/MISIKEX/rpi-kiosk-core.git "$tmpdir"
  cd "$tmpdir"

  chmod +x kiosk_setup.sh
  ./kiosk_setup.sh
)
```

A források a futás végén automatikusan törlődnek. Módosítás vagy új modul beállítása esetén ugyanaz a parancs újra futtatható: a telepítő felülírja a saját fájljait, és lecseréli a korábban megjelölt konfigurációs blokkokat.

Az alapértelmezett célrendszer Raspberry Pi 4, Debian 13/Trixie Desktop, labwc/Wayland és 1920×1080-as HDMI-monitor.
