# Ledge

<img src="assets/icon.png" width="128" alt="Ledge icon">

A **notch extension** for macOS: a small panel that grows out of the notch (or floats under the menu bar on Macs
without one) and puts the things you reach for most one hover away.

- **Your own sections:** add, reorder and rename them, pick an SF Symbol for each, and fill them with widgets,
  including your own app launchers, Shortcut buttons and results, links, notes and clocks
- **Nextcloud drop:** drag files in and they upload to the server folder you chose, or copy into a synced folder.
  The app password is kept in your Keychain
- **Home:** what's playing from any app or browser, with controls, plus calendar events
- **Assistant:** type or speak to OpenVA (optional, needs its Ledge bridge) and see replies and timers
- **Watch:** heart rate, steps and battery from a Garmin watch via Instinct Companion (optional)
- **Focus:** Pomodoro with a ring around the closed extension. Make Shortcuts named "Ledge Focus On" and
  "Ledge Focus Off" (Set Focus action) to have it switch Do Not Disturb
- **Shelf:** drop files on the notch, drag them out later, or AirDrop them
- **Mirror:** camera preview, on only while the tab is open
- **Progress:** a ring for downloads and Finder copies, with a tick when they finish
- **Privacy dot:** green for camera, orange for microphone, with the recording app's name
- **Popups:** volume, brightness and Bluetooth headphones; watch alerts; a morning brief
- **Lock screen:** a small extension that expands on hover. Choose its sections in Settings. Files, the assistant
  and the camera are never available there
- **Shapes:** notch, pill, triangle, square or a drawn outline. Content reflows and scales to fill the shape.
  Swipe-Shape mode: hold ⌥ and swipe a loop on screen to make the panel that shape
- **Detached style** and a **split** second bubble when two things are running

## Build and run

    ./scripts/build_app.sh
    open build/Ledge.app

Ledge has no Dock icon. Use its menu bar icon for settings and quit. Requires macOS 14 or later and Xcode's
command line tools.

## Limits

- Now Playing comes from a private macOS framework (MediaRemote). Since macOS 15.4 only system processes may read
  it, so Ledge loads a small library (`Helper/`) into `/usr/bin/perl`. The lock screen view and brightness readout
  also use private frameworks. A macOS update can break any of these.
- The app is ad-hoc signed, so macOS may ask for permissions again after a rebuild.

## Disclaimer

Ledge is an independent project. It is not affiliated with, endorsed by or sponsored by Apple, Garmin or any other
company. Product names are used only to describe compatibility and belong to their owners.

## Download

Grab `Ledge-0.2.0-macos-arm64.zip` from the Releases page (Apple silicon, macOS 14+). The app is ad-hoc signed, not
notarized, so after unzipping run `xattr -dr com.apple.quarantine Ledge.app` once, or right-click it and choose Open.

## License

MIT, see [LICENSE](LICENSE). It is compatible with OpenVA (MIT) and the other open-source pieces Ledge talks to.
