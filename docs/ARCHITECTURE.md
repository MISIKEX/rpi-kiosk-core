# Telepítőarchitektúra

## Tervezési célok

1. Egyetlen, TEMP-be klónozható belépési pont.
2. Gyors telepítés: a csomagok egy összevont APT-lépésben kerülnek fel.
3. Biztonságos újrafuttatás: saját fájlok és megjelölt blokkok felülírása.
4. Valódi hibakezelés: minden háttérfolyamat kilépési kódja ellenőrzött.
5. Moduláris bővíthetőség.
6. A kezelőpanel és az inaktív KIOSK nézet gyors, sorosított váltása.
7. A Raspberry Pi OS saját kijelzőblankolásának kikapcsolása, hogy az idle oldal folyamatosan látható maradjon.
8. Chromium renderer-szintű állapotfigyelés és fokozatos önhelyreállítás.
9. Saját Plymouth téma és korlátozott persistent journal használata, csomagfrissítéstől és reboottól független diagnosztikával.
10. Hibás funkciókombinációk automatikus normalizálása, például Waylandot igénylő KIOSK funkciók esetén a labwc/Wayland modul bekapcsolása.

## Könyvtárak

```text
kiosk_setup.sh                         Interaktív beállítás, flottaprofil és telepítési sorrend
lib/core.sh                            Naplózás, kérdések, validáció, fájlműveletek
modules/packages.sh                    APT-csomagok és függőségek
modules/session.sh                     labwc, seatd, greetd/LightDM
modules/browser.sh                     Chromium-konfiguráció és policy
modules/appearance.sh                  háttér, splash, kurzor, labwc autostart
modules/hardware.sh                    bootparaméterek, kijelző, hang, CEC, Wi-Fi és hardveres watchdog
modules/netwatch.sh                    internet + Chromium renderer watchdog és journal
_assets/                               választható háttérkép és Plymouth bootlogó
templates/kiosk-halozatikapcsolat.jpg  a helyi offline képernyő képe
templates/rpi-kiosk-browser            work/idle Chromium folyamatvezérlő
templates/rpi-kiosk-netwatch           futó watchdog
templates/rpi-kiosk-chromium-health.py renderer JavaScript health-check
templates/rpi-kiosk-offline.py         helyi Wayland offline képernyő
templates/cec/                         HDMI-CEC gombkiosztás és beállítóprogram
templates/journald/                    korlátozott persistent journal
templates/networkmanager/              Wi-Fi-energiatakarékosság beállítása
templates/plymouth/                    saját rpi-kiosk Plymouth téma
templates/systemd/                     rendszer- és felhasználói szolgáltatások, hardveres watchdog
tests/test.sh                          statikus, higiéniai és funkcionális ellenőrzés
```

## Telepítési életciklus

```text
preflight
  → interaktív kérdések és értékellenőrzés vagy a --fleet profil betöltése
  → terv megjelenítése (--plan esetén itt véget ér)
  → felhasználói jóváhagyás
  → adminisztrátori jogosultság és --fleet esetén a célgép ellenőrzése
  → egyesített csomagtelepítés
  → modulok alkalmazása
  → systemd- és fájlellenőrzés
  → opcionális reboot
```

Az interaktív ág a válaszok alapján egyezteti a modulok függőségeit. A `--fleet` profilnál a [telepítő](../kiosk_setup.sh) csak jóváhagyás után, a csomagműveletek előtt ellenőrzi a Pi 4 hardvert, az arm64 architektúrát, a Trixie rendszert, a csatolt bootpartíciót és a LightDM automatikus labwc-bejelentkezését. A `--fleet --plan` előnézetből ezért még nem derül ki, hogy a gép alkalmas-e a telepítésre.

A flottaprofil a csomagműveletek után a `/var/lib/rpi-kiosk/fleet-install-pending` fájlban rögzíti a felhasználót és a kijelzőt. Folytatáskor ezeknek és az esetleg már létrejött `/etc/rpi-kiosk/browser.env` tartalmának egyezniük kell. A sikeres végellenőrzés törli a jelzőt. Már beállított gépen az interaktív telepítőt használd.

## Kezelt konfigurációk

A megosztott konfigurációkban az alábbi jelölők határolják a telepítő által kezelt blokkokat.

```text
# RPI_KIOSK_MANAGED_BEGIN
...
# RPI_KIOSK_MANAGED_END
```

Újrafuttatáskor a teljes korábbi blokk törlődik, majd az új állapot egyszer kerül be. Sérült blokk esetén a telepítő megőrzi a fájlt és hibát jelez. A firmware-blokk `[all]` fejléccel indul, így a beállításokat a korábbi hardverszűrők sem korlátozzák. A régi `KIOSKPARANCS` blokkokat és a korábbi KIOSK szolgáltatás-/fájlneveket a migráció célzottan eltávolítja.

A `cmdline.txt` egysoros kernelparancssorát a telepítő paraméterenként szerkeszti. Minden futáskor törli az összes `video=` értéket, a `splash` és a `plymouth.ignore-serial-consoles` paramétert. Rögzített felbontásnál egyetlen új `video=` értéket ír be, bekapcsolt splash esetén pedig visszateszi a két splash-paramétert. A korábbi `console=tty3` bejegyzést `console=tty1` értékre cseréli, és eltávolítja a Raspberry Pi Imager `ds=nocloud;i=rpi-imager-` kezdetű első indítási paraméterét. A work/idle váltáshoz a `consoleblank=0` értéket állítja be, az előző értéket elmenti a kikapcsoláskori visszaállításhoz.

A teljesen saját fájlok `rpi-kiosk-*` néven kerülnek telepítésre, ezért pontosan azonosíthatók és biztonságosan frissíthetők. A migrációs kód kizárólag a már telepített régi gépek kompatibilitása miatt marad a core-ban; külső vagy korábbi GitHub repositoryt nem használ.

## Chromium folyamatmodell

A böngészővezérlő külön work és idle profilt használ. Váltáskor az új nézet előbb elindul, majd a korábbi, PID-del azonosított folyamat szabályosan leáll. A művelet `flock` zárolást használ, így az egymásra futó idle/resume események sorban hajtódnak végre.

A work és idle Chromium külön, kizárólag localhoston figyelő DevTools portot használ. A watchdog a DevTools WebSocketen JavaScriptet futtat a rendererben, ezért egy élő, de befagyott Chromium processzt is meg tud különböztetni egy valóban válaszoló böngészőtől.

Elérhető kioszkoldal mellett ismétlődő renderer-hiba esetén a watchdog megjeleníti a helyi offline képet, és újraindítja a Chromiumot. Az offline kép az oldal elérhetetlenségekor is megjelenik. Az URL visszatérésekor a watchdog egy Chromium-helyreállítást indít.
A böngésző a grafikus felhasználó külön systemd scope-jában fut, így a
watchdog-szolgáltatás újraindítása közben is futva marad.
Három sikertelen helyreállítás után a `systemctl --force reboot` parancsot kéri.
Az internetellenőrzés a Chromium helyreállításától függetlenül fut.
Alapértelmezés szerint 30 másodpercenként indul próba, így a kimaradás
kezdetétől az első sikertelen próba indításáig közel 30 másodperc is eltelhet.
A watchdog a rendszer monoton üzemideje alapján az első sikertelen próba
kezdetétől számítja a beállított 1–5 perces határidőt (alapérték 5 perc).
A sikeres próba törli a határidőt. Ha a kimaradás a határidőig tart,
a watchdog kényszerített újraindítást kér.

## Diagnosztika és boot

A KIOSK watchdog bekapcsolásakor a telepítő saját journald drop-int használ, legfeljebb 64 MB és 7 nap megőrzéssel. Ez lehetővé teszi az előző boot vizsgálatát anélkül, hogy korlátlan naplónövekedést engedne.

A splash saját `/usr/share/plymouth/themes/rpi-kiosk/` témába kerül.
Az `rpd-plym-splash` csomag konfiguráláskor újraválaszthatja a `pix` témát.
A `99-rpi-kiosk-splash` dpkg-hook a csomagkonfigurálás után ellenőrzi a
témát. Eltérés esetén visszaállítja az egyedi témát és újraépíti az
initramfs-t. Sikertelen építés után a `splash-rebuild-pending` állapotjelző
alapján a következő futás újrapróbálja. A splash kikapcsolása a hookot is eltávolítja.

## Új modul hozzáadása

Egy új modul:

1. a `modules/` könyvtárban kapjon külön fájlt;
2. csak a saját, `rpi-kiosk-*` nevű fájljait kezelje;
3. legyen engedélyezési és kikapcsolási útvonala;
4. újrafuttatáskor ne készítsen második konfigurációt vagy szolgáltatást;
5. az alkalmazás után ellenőrizze a létrehozott fájlokat/szolgáltatásokat;
6. a szükséges csomagokat a `build_package_list` függvényhez adja hozzá;
7. kapjon szintaktikai vagy funkcionális tesztet;
8. ne vezessen be külső, korábbi KIOSK repositoryra mutató futásidejű függőséget.
