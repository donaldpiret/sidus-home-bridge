# Contributing

Use a branch for each change. Run `./build.command` before opening a pull request. Include the macOS version, fixture model and firmware when reporting compatibility. Distinguish a successful proxy connection from a visible response on the light.

## Where to start

| File under Sources/SidusHomeBridge | Responsibility |
| --- | --- |
| main.swift | Menu bar, setup, launch at login and pairing UI |
| Import.swift | Offline exports and legacy device identity |
| Project.swift | Project validation, storage, counters and Sidus API |
| Home.swift | Apple Home accessories, pairing and state |
| Bluetooth.swift | Proxy discovery, connection and recovery |
| Mesh.swift | Packet encoding and decoding |

Use synthetic keys for protocol tests and mocked responses for cloud changes. The optional recording comparison skips automatically when SIDUS_REFERENCE is unset. Keep private recordings outside the checkout. To regenerate the bundled icon after editing the drawing code, run `swift Mac/Icon.swift` and copy `build/AppIcon.iconset/icon_256x256.png` to `docs/icon.png`.

## Before sharing

Review the staged diff. Remove credentials, mesh keys, network identifiers, serial numbers, pairing codes, QR images and raw captures. Use a private reporting channel for security concerns.
