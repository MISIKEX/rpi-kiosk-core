# Raspberry Pi KIOSK – Alu-Technika Kft.

Gyorsan telepíthető és biztonságosan újrafuttatható kioszkrendszer Raspberry Pi 4 gépekhez.

Ez a repository a kioszkrendszer **egyetlen aktívan karbantartott forrása**.

## Támogatott célrendszer

- Raspberry Pi 4
- Raspberry Pi OS (64 bit), Desktop, Debian 13 (Trixie)
- Wayland és labwc
- 1920×1080-as HDMI-monitor

## Gyors telepítés

Új Pi-n a Raspberry Pi OS Desktop első indítása után állítsd be a hálózatot,
valamint a labwc/Wayland asztali munkamenetet automatikus bejelentkezéssel a
kioszk felhasználójához. Ezt ellenőrizd a Raspberry Pi Control Centre
rendszerbeállításaiban. [Hivatalos Raspberry Pi útmutató](https://www.raspberrypi.com/documentation/computers/configuration.html)

A `--fleet` profil a működő flotta beállításait adja új géphez. A kezelőpanel
az ARES, a kioszkoldal 20 másodperc tétlenség után indul, a Chromium inkognitóban
fut. Az egyedi bootlogó és a helyi offline kép része a profilnak. Az SSH- és
Tailscale-hozzáférést az adott géphez külön kell beállítani.

A telepítő már az első futáskor törli a `cmdline.txt` összes korábbi `video=` értékét. Rögzített felbontásnál a kiválasztott kijelzőmódot írja be. A `splash` és `plymouth.ignore-serial-consoles` paramétereket is törli, és csak bekapcsolt splash esetén írja vissza. Ha egyedi kijelzőmódot használsz, telepítés előtt jegyezd fel. A további bootmódosításokat a [kezelt konfigurációk leírása](docs/ARCHITECTURE.md#kezelt-konfigurációk) részletezi.

Az alábbi parancs ideiglenes könyvtárba klónozza a projektet. Kilépéskor csak az eredeti útvonalon és azonosítóval megtalált klónt távolítja el. A telepített beállítások és a `/var/lib/rpi-kiosk/` visszaállítási adatai megmaradnak.

```bash
(
  set -e
  tmpdir="$(mktemp -d /tmp/rpi-kiosk.XXXXXXXX)"
  clone_id="$(stat -c '%d:%i' -- "$tmpdir")"
  readonly tmpdir clone_id
  cleanup_clone() {
    cd / || exit 1
    if [[ "$tmpdir" =~ ^/tmp/rpi-kiosk\.[a-zA-Z0-9]{8}$ && -d "$tmpdir" &&
          "$(realpath -e -- "$tmpdir")" == "$tmpdir" &&
          "$(stat -c '%d:%i' -- "$tmpdir")" == "$clone_id" ]]; then
      rm -rf -- "$tmpdir"
    else
      printf 'A könyvtár azonossága nem igazolható, a törlés kimaradt. %s\n' "$tmpdir" >&2
      exit 1
    fi
  }
  trap cleanup_clone EXIT

  echo "TEMP mappa: $tmpdir"
  git clone --depth 1 https://github.com/MISIKEX/rpi-kiosk-core.git "$tmpdir"
  cd "$tmpdir"

  bash kiosk_setup.sh --fleet
)
```

Az összegzés telepítés nélkül is megtekinthető a `bash kiosk_setup.sh --fleet --plan`
paranccsal. A telepítő a jóváhagyás után, a csomagtelepítés előtt követeli meg a 64 bites
Pi 4-et, a csatolt bootpartíciót és a kioszkfelhasználó LightDM/labwc automatikus bejelentkezését.
Félbeszakadt flottatelepítés után ugyanazzal a felhasználóval, kijelzővel és flotta-beállításokkal
a `--fleet` újra futtatható.
Már konfigurált gépen a `bash kiosk_setup.sh` interaktív útvonalat
használd, ahol a gép egyedi opciói megadhatók.

Mindhárom kép a forrás része:

- `_assets/splashscreens/splash.png` – a saját Plymouth bootlogó
- `templates/kiosk-halozatikapcsolat.jpg` – helyi kép hálózatra várakozáskor
- `_assets/wallpaper/wallpaper.png` – választható asztali háttér az interaktív telepítőben

## Működés

A normál, aktív nézet a helyi kezelőpanel. A `swayidle` figyeli a felhasználói aktivitást:

- egér- vagy billentyűaktivitáskor a kezelőpanel indul;
- az alapértelmezett 20 másodperces inaktivitás után az inaktív KIOSK oldal indul;
- normál work/idle váltáskor a vezérlő elindítja az új Chromium-folyamatot, ellenőrzi a PID-jét, majd 0,8 másodperc múlva megkezdi a régi folyamat leállítását.
- a két nézet külön böngészőprofilt és külön localhost DevTools portot használ;
- zárolás és PID-ellenőrzés akadályozza meg a párhuzamos vagy idegen Chromium-folyamatok leállítását;
- a Raspberry Pi OS saját képernyőblankolása letiltásra kerül, hogy az inaktív KIOSK oldal folyamatosan látható maradjon.

A telepítő a kiválasztott funkciók függőségeit konzisztensen kezeli: Waylandot igénylő KIOSK funkciók esetén a labwc/Wayland modul automatikusan bekapcsol, a renderer-watchdog Python futtatókörnyezete pedig explicit csomagfüggőség.

### KIOSK watchdog

A watchdog nem csak azt ellenőrzi, hogy van-e internetkapcsolat. A Chromium renderer állapotát is tényleges JavaScript-végrehajtással ellenőrzi a kizárólag `127.0.0.1` címre kötött DevTools porton.

Alapértelmezett működés:

- internetellenőrzés 30 másodpercenként, a Chromium ellenőrzésétől függetlenül;
- tartós internetkimaradáskor a watchdog az első sikertelen próba kezdetétől számított 5 perc elteltével kényszerített rendszer-újraindítást kér;
- elérhető kioszkoldal mellett 3 egymást követő renderer-hiba után Chromium `force-restart`;
- 3 egymást követő sikertelen Chromium-helyreállítás után kényszerített rendszer-újraindítás;
- a systemd hardveres reboot-watchdog 30 másodperc után reseteli a Pi-t, ha a szabályos reboot a végső leállítási fázisban beragad;
- az aktuális work/idle URL elérhetőségének figyelése;
- ha egy korábban elérhetetlen kioszk URL visszatér, friss Chromium-helyreállítás történik.

A böngészővel együtt telepített watchdog indításkor és kapcsolatkimaradáskor a helyi
`kiosk-halozatikapcsolat.jpg` képet jeleníti meg teljes képernyőn. Az offline képernyő
a labwc rétegén, a böngészőtől függetlenül fut. Akkor fedi fel újra a kioszkot,
amikor a hálózat és az aktuális kioszkoldal elérhető, és a Chromium megnyitotta az oldalt.

A watchdoghoz korlátozott persistent journal tartozik. Ez maximum 64 MB rendszerjournalt és legfeljebb 7 napnyi diagnosztikai előzményt tart meg, így reboot után is visszanézhető, mi történt közvetlenül a hiba előtt.

### Plymouth splash

Az Alu-Technika bootlogó saját Plymouth-témát használ a
`/usr/share/plymouth/themes/rpi-kiosk/` könyvtárban. A Raspberry Pi OS
`rpd-plym-splash` csomagja frissítéskor visszaállíthatja az aktív témát
`pix`-re. A telepítő által beállított dpkg-hook ilyenkor újra kiválasztja
az egyedi témát, és újraépíti az initramfs-t.

## Választható modulok

- APT csomaglista és rendszerfrissítés
- labwc / Wayland
- Chromium kioszk mód
- greetd autologin
- work/idle URL-váltás
- hálózatra várás
- egérkurzor elrejtése
- Alu-Technika háttérkép
- saját Alu-Technika Plymouth splash téma
- 1080p kijelzőmód és forgatás
- HDMI-hang
- HDMI-CEC távirányító
- internet + Chromium renderer watchdog automatikus helyreállítással
- korlátozott persistent systemd journal

## Tartósan telepített elemek

A telepítő a kiválasztott moduloktól függően a következő helyeken kezeli a fájlokat.

- `/etc/rpi-kiosk/` – kioszkbeállítások
- `/etc/chromium/policies/managed/99-rpi-kiosk.json` – a kioszkböngésző Chromium-házirendje
- `/etc/greetd/config.toml` – automatikus bejelentkezés a greetd modul használatakor
- `/etc/rc_keymaps/rpi-kiosk-cec.toml` – a HDMI-CEC távirányító gombkiosztása
- `/var/lib/rpi-kiosk/` – minimális állapot és visszaállítási információ
- `/usr/local/bin/rpi-kiosk-*` – futó segédprogramok
- `/usr/local/libexec/rpi-kiosk-chromium-health` – Chromium renderer health-check
- `/usr/local/share/rpi-kiosk/` – telepített grafikai elemek
- `/usr/share/plymouth/themes/rpi-kiosk/` – saját Plymouth téma
- `/etc/dpkg/dpkg.cfg.d/99-rpi-kiosk-splash` – a saját téma megőrzése csomagfrissítéskor
- `/etc/NetworkManager/conf.d/99-rpi-kiosk-wifi.conf` – kikapcsolt Wi-Fi-energiatakarékosság az alapértelmezést használó profiloknál
- `/etc/systemd/system/rpi-kiosk-*.service` – választható szolgáltatások
- `/etc/systemd/user/rpi-kiosk-offline.service` – a kioszk helyi offline képernyője
- `/etc/systemd/journald.conf.d/90-rpi-kiosk-persistent.conf` – korlátozott persistent diagnosztikai journal
- `/etc/systemd/system.conf.d/90-rpi-kiosk-watchdog.conf` – 1 perces runtime watchdog és 30 másodperces reboot-fallback
- `~/.config/labwc/` – megjelölt, duplikációmentes labwc-blokkok
- `~/.local/state/rpi-kiosk/chromium/` – elkülönített work/idle Chromium-profilok

A `run_step` által futtatott parancs hibájánál a telepítő megpróbálja annak kimenetét a `~/rpi-kiosk-install-error.log` fájlba menteni. A közvetlenül jelzett hibák, például a végellenőrzéskor észlelt hiányzó fájlok üzenetei csak a terminálban jelennek meg. Sikeres telepítéskor a telepítő törli a korábbi hibanaplót.

## Fejlesztés és ellenőrzés

Frissítés ellenőrzésekor a [csomagválasztásból](modules/packages.sh) és az engedélyezett modulokból indulj ki. A Chromium, a labwc/Wayland, a watchdog Python-környezete és a választható modulok függőségei mellett vizsgáld a [CI eszközeit](.github/workflows/ci.yml) is. A támogatott Raspberry Pi OS csomagjait vedd alapul. A telepítő forrása önmagában nem igazolja egy adott Pi futó verzióit.

Linuxon a projekt gyökeréből futtasd a helyi ellenőrzéseket Git, Bash és Python 3 használatával.
A helyi Python-függőségeket külön virtuális környezetbe telepítsd.
A fejlesztői gép és a Pi rendszer-Pythonját hagyd érintetlenül.

A telepítő célja továbbra is a saját Raspberry Pi hardver. A teljes telepítőt ne futtasd a fejlesztői munkaállomáson: a Pi OS, boot-, GPIO-, kijelző-, Wayland- és eszközfüggő viselkedést csak a külön kijelölt céleszköz igazolhatja. Hardvertelepítő csak külön telepítési kérésre futtatható; a helyi klón létrehozása nem telepítési felhatalmazás.

```bash
bash tests/test.sh
```

A teszt ellenőrzi a Bash-szintaxist, a Python health-check szintaxisát, a konfigurációvalidálást, a kezelt blokkok ismételt frissítését, a bootparaméter-kezelést, a work/idle Chromium-váltást, a külön localhost debug portokat és a `force-restart` működését. A repository-higiénia tesztje megakadályozza a korábbi, törölt KIOSK repók hivatkozásainak visszakerülését. A GitHub Actions CI minden push után automatikusan futtatja ezeket az ellenőrzéseket.

Részletes felépítés: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
