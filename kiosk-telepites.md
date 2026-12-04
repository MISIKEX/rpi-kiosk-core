# KIOSK mód telepítése

A [gyors telepítés](README.md#gyors-telepítés) az új Raspberry Pi OS Desktop
gépekhez a flotta profilt használja. A meglévő kioszkokhoz ugyanott található
az interaktív telepítés belépési pontja.

Az első újraindítás után ellenőrizd a bootlogót, a labwc munkamenetet,
a Chromium aktív és 20 másodperc után megjelenő inaktív nézetét. A két
felügyeleti szolgáltatás állapota a kioszk felhasználójaként ellenőrizhető.

```bash
systemctl is-active rpi-kiosk-netwatch.service
systemctl --user is-active rpi-kiosk-offline.service
iw dev wlan0 get power_save
```
