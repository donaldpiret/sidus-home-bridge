<p align="center"><img src="docs/icon.png" width="128" alt="Sidus Home Bridge"></p>

# Sidus Home Bridge

Control Aputure lights from Apple Home through a Mac within Bluetooth range. This unofficial Swift menu-bar app connects to a Sidus mesh proxy and presents each fixture as a light in Home. After setup, commands travel over the local network and Bluetooth. You can quit Sidus Link and amaran Desktop.

| Fixture | Power | Brightness | White temperature | Hue and saturation |
| --- | --- | --- | --- | --- |
| LS 300x | Yes | Yes | Yes | No |
| STORM 80c | Yes | Yes | Yes | Yes |

These are the target fixtures. Other models and firmware versions may behave differently. The bridge is experimental and Apple Home may flag it as an uncertified accessory.

> **Use one controller per mesh.** This bridge sends from address `0001`, which Sidus Link can also use. Quit other controllers before setup. Reusing sequence numbers can cause lights to ignore commands and may require rebuilding the mesh.

## Build on macOS

Use an Apple silicon Mac, macOS 13 or later and a current full Xcode installation selected in Command Line Tools. From the repository root, run this command or double-click the same file in Finder.

```sh
./build.command
```

Swift Package Manager downloads the pinned dependencies on the first build. The script runs the release tests, assembles the app, signs it locally, verifies the signature, and runs an offline self-test. No Sidus credentials, lights or Apple developer account are required to build.

- Drag `build/SidusHomeBridge.app` into Applications.
- To transfer the app to another compatible Mac, use `build/SidusHomeBridge.zip`. The build is ad hoc signed and has no Apple notarization.
- For development, open `Package.swift` in Xcode. Run `swift test -c release` for tests alone. Use the packaged app for Bluetooth permissions and launch at login.

## Connect your lights

1. Leave the fixtures on mains power. Stop any old bridge and disable its login item.
2. Open Sidus Home Bridge. Choose **Import Bridge Configuration…** and select a JSON export from any folder. Review the filename and lights, then choose **Use Lights**. Alternatively, choose **Sign In** with your Sidus Link region and select a project.
3. Allow Bluetooth and local network access when prompted. Check the lightbulb menu for the connected proxy. A connected proxy can forward commands to other lights on the mesh.
4. Choose **Pair with Apple Home…**. On your iPhone, open Home, tap **+ → Add Accessory**, then scan the QR code. A new bridge has a new identity. Existing rooms and automations do not migrate automatically.
5. Check **Launch at Login** in the lightbulb menu. Approve it in System Settings → General → Login Items if prompted. The bridge runs after you sign in to macOS. Keep the Mac awake while the display sleeps.

To change projects, choose **Import Bridge Configuration…** or **Refresh project…** from the lightbulb menu. Quit and reopen the app to apply a replacement. Cancelling leaves your saved project unchanged.

## Offline import and migration

The filename is flexible. The importer expects the original bridge export format shown below. Replace the placeholders with your private 32-character hexadecimal keys. Fixture addresses are hexadecimal.

```json
{
  "net_key": "<network key>",
  "app_key": "<application key>",
  "lights": [
    {"address": "0003", "name": "LS 300x"},
    {"address": "0004", "name": "STORM 80c", "profile": "storm80c", "color": true}
  ]
}
```

When migrating from the old controller, place its matching `mesh-state.keys.json` beside the export if available. The importer reads the sequence reservation for address `0001`. The bridge starts above the highest of 4096, the imported reservation, a readable local Sidus app counter, and its own stored reservation.

When moving an existing Swift installation, quit the old copy and privately transfer the entire `~/Library/Application Support/SidusHomeBridge` directory before opening the new copy. It holds mesh keys, Apple Home pairing data and sequence reservations. Avoid restoring older counters or running both copies.

## Troubleshooting

- **Sidus error 40009** means sign-in is limited. Avoid repeated attempts. Try offline import or wait about an hour before retrying. The server decides when to accept another sign-in.
- **Sign-in and privacy.** Only sign-in and project refresh contact the private Sidus API. The bridge reuses a valid legacy device ID from `~/.config/sidus-bridge/device-id`, attempts logout after project retrieval and warns if logout fails. It saves no password or session token.
- **A light does not respond.** Check mains power, Bluetooth permissions and distance to the proxy. Quit other controllers and choose **Reconnect Bluetooth**. Commands are unacknowledged. Home may show the last requested value until a fixture reports its state.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for the source layout, test guidance and reporting issues. Never post a configuration export, pairing code, account details or raw Bluetooth capture.

## Credits and license

Released under the [MIT license](LICENSE). This independent project builds on [HAP](https://github.com/Bouke/HAP) by Bouke Haarsma and [CryptoSwift](https://github.com/krzyzanowskim/CryptoSwift). Earlier Bluetooth experiments used [wesbos/amaran-BLE-control](https://github.com/wesbos/amaran-BLE-control). Third-party notices ship in the app under `Contents/Resources/Notices.txt`.

This product includes software developed by the "Marcin Krzyzanowski" (http://krzyzanowskim.com/).
