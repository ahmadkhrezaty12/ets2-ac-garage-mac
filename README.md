# Garage (الكراج): ETS2 and Assetto Corsa launcher and dashboard for the Mac

A small SwiftUI launcher for the Windows versions of **Euro Truck Simulator 2**
and **Assetto Corsa** under Wine (CrossOver or the free Sikarugir), plus a **phone dashboard**
for ETS2. The interface is in Arabic. Experimental, built for one setup and
shared in case it helps. Not affiliated with SCS Software, Kunos, CodeWeavers or
Sikarugir, and it contains no game files.

[العربية تحت](#العربية)

## What it does

- Picks the environment, graphics mode and screen, then starts the game
- Assetto Corsa: picks mode, car and track, and starts the session directly
- Starts the [PXN V10 Pro force feedback daemon] and sets its strength (optional)
- Serves a live ETS2 dashboard to a phone on the same network: speed, gear,
  fuel, job and a moving map

[PXN V10 Pro force feedback daemon]: https://github.com/ahmadkhrezaty12/pxn-v10-pro-mac-ffb

## Build

Needs macOS 14 or newer on Apple Silicon and Xcode's command line tools.

```bash
brew install mingw-w64 python
./dash/plugin/build.sh          # optional: the ETS2 telemetry plugin
./install.sh /path/to/t150d     # the daemon's path is optional
```

Not included, because they belong to others:

| | Where it goes |
|---|---|
| SCS Telemetry SDK (`include/`) | `dash/plugin/sdk/` |
| Map tiles `ets2.pmtiles`, `world.pmtiles` from TruckSim Maps | `dash/tiles/` |
| City list `ets2-search.geojson` from TruckSim Maps | `dash/web/places.geojson` |

Without the tiles the dashboard still works, without its map.

The launcher expects a bottle named `ETS2`; the paths are at the top of
`garage/Sources/main.swift` (`enum Paths`).

**Privacy:** the dashboard server answers anyone on your local network while it
runs. Do not run it on public Wi-Fi.

## Licence

GPL-3.0 ([LICENSE](LICENSE)). `dash/web/proj.js` is ported from
[truckermudgeon/maps](https://github.com/truckermudgeon/maps) (GPL-3.0).
`dash/web/vendor/` holds MapLibre GL JS 4.7.1 and PMTiles (BSD-3-Clause).

---

<div dir="rtl">

## العربية

تطبيق صغير للماك بيشغّل نسخ الويندوز من **ETS2** و**Assetto Corsa** عن طريق
Wine (‏CrossOver أو Sikarugir المجاني)، ومعه **شاشة عدادات على الموبايل** لـ ETS2.

- بتختار الدقة والشاشة، وبـ Assetto بتختار السيارة والحلبة وبتفوت دغري.
- بيشغّل برنامج الفورس فيدباك تبع مقود PXN V10 Pro وبيضبط قوته.
- العدادات بتنفتح من الموبايل على نفس الشبكة.

معمول على جهاز واحد، فممكن تحتاج تعدّل المسارات بأول ملف `main.swift`.
وما فيه ملفات ألعاب ولا خرائط، ولازم تجيبهم من أصحابهم متل ما مكتوب فوق.

</div>
