# MYTHRA

An original **mobile dig-and-defend** game inspired by classic voxel survival (CastleMiner Z–style fantasy): mine a world, raise construction projects, craft better tools, and hold out against the night horde.

This is **not** affiliated with DigitalDNA Games or CastleMiner.

## Play (web / iPhone Safari)

```bash
cd Depthkeep/web
npm start
```

Open `http://127.0.0.1:8765` — on iPhone, use **Share → Add to Home Screen** for a full-screen app feel.

### Controls

| Input | Action |
| --- | --- |
| Left stick (touch) / WASD | Move |
| Drag right side / mouse look | Look |
| Hold Mine / LMB | Dig or melee |
| Place / RMB | Place selected block |
| Jump / Space | Jump |
| Hotbar taps / 1–6 | Select item |
| Menu / E | Craft & pack |

## iOS native shell

`ios/Depthkeep` is a thin SwiftUI + `WKWebView` host that loads the bundled `web/` game. Open `Depthkeep.xcodeproj` in Xcode on a Mac, pick your team, and Run on a device/simulator — or archive an IPA.

Portrait-only, requires iOS 16+.

## Save data

Progress auto-saves in `localStorage` (web) / WebView storage (iOS) on this device.
