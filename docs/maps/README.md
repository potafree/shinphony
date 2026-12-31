# Shinphony Cross-Platform Product Maps (`iOS ↔ Android`)

Single source of truth for **Phone**, **Tablet (Portrait & Landscape)**, and **Foldable (Book vertical hinge & Tabletop horizontal hinge)** parity across `native-ios/` and `native-android/`.

| Map | Human Doc | Machine-Readable | Purpose |
|---|---|---|---|
| **Feature Map** | [`FEATURE_MAP.md`](FEATURE_MAP.md) | [`feature-map.json`](feature-map.json) | 80 concrete user-facing features across 10 domains with per-form-factor parity status and exact iOS/Android file anchors |
| **UI Map** | [`UI_MAP.md`](UI_MAP.md) | [`ui-map-android.json`](ui-map-android.json) + [`../ui-atlas/page-map.json`](../ui-atlas/page-map.json) | 5 canonical form-factor profiles, breakpoints, layout containers, and 1:1 iOS Atlas ↔ Android Roborazzi scene index |
| **Engine Map** | [`ENGINE_MAP.md`](ENGINE_MAP.md) | [`engine-map.json`](engine-map.json) | Native engine inventory, sharing contracts, source and benchmark anchors |
| **Interaction Map** | [`INTERACTION_MAP.md`](INTERACTION_MAP.md) | — | Complete navigation, gesture, long-press/right-click context menu, swipe, hardware keyboard shortcut, SplitView, and Foldable Book/Tabletop hinge contract |

## Validation Gate

Run after any feature, layout, or interaction change on either platform:

```bash
python3 tool/check_maps.py
```
