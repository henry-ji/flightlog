# FlightLog

English · [简体中文](README.zh-CN.md)

Explore your flights on an offline globe, keep a boarding pass for each trip, and see how far you’ve flown each year. Your log stays on your device. You can also sync it across devices through a private GitHub repository you control.

[Official website](https://flightlog.henry.cn.eu.org/) · [Download v3.0.1](https://github.com/henry-ji/flightlog/releases/tag/v3.0.1) · [Installation](#installation) · [Desktop](#desktop) · [iPhone and iPad](#iphone-and-ipad) · [Android](android/README.md)

## What’s new in 3.0.1

The offline globe keeps coastlines visible when you start or stop dragging. Improved texture filtering reduces shimmer near the horizon and across the international date line on desktop, in the browser and on mobile.

## Desktop

![Airline routes across the Pacific on the offline globe in dark mode](docs/en/map.png)

Select an airport to see arrivals and departures, or select a route to see flights in both directions. You can still pan and zoom with the sidebar open. Click outside it to dismiss it.

| Flight log | Insights |
| --- | --- |
| ![Flight records with scheduled and actual arrival times](docs/en/log.png) | ![Distance flown, annual activity and route breakdown](docs/en/stats.png) |

## iPhone and iPad

| Offline globe | Route details | Flight log | Insights |
| :---: | :---: | :---: | :---: |
| ![Globe in light mode](docs/en/ios-map.png) | ![Flights between Beijing and Shanghai](docs/en/ios-drawer.png) | ![Boarding passes in date order](docs/en/ios-log.png) | ![Distance and yearly flight counts](docs/en/ios-stats.png) |

On wide iPad and unfolded iPhone Duo windows, drag the sidebar handle to expand or collapse the flight list. Tap a boarding pass to focus the map and replay the route. Narrow windows use a single column.

Drag to rotate the globe, pinch to zoom, or double-tap to zoom in. Tap a route and swipe up to expand the flight list. At the top of the list or a flight’s details, pull down and release to return to half height.

All screenshots above show FlightLog 2.2.0 with the same 34 fictional flights.

## Android

On Android 10 or later, tap an airport or route to open its flights. Swipe up for details or switch to the log and yearly insights. See the [Android guide](android/README.md) for backup and sync settings.

## Language

FlightLog supports English and Simplified Chinese. It follows the system language by default and uses English when there’s no match. Each device remembers its own preference.

- **Android** — Choose your language in FlightLog settings.
- **Desktop and browser** — Open **Settings & data → Language** and select System, 简体中文 or English.
- **iPhone and iPad** — Tap **Language** in FlightLog settings to open the app’s settings in iOS. Choose your preferred language there.

## What you can track

- **Routes** — See great-circle routes in airline colors. Shared routes show each carrier’s share of flights. Switch from the offline globe to a street, satellite or dark map.
- **Flights** — Record local scheduled and actual times, aircraft type, registration, cabin, seat and notes. Search by flight number, airport, city or aircraft. Filter by airline or year.
- **Insights** — Compare years, explore your most visited airports and most frequent airlines, and review flight time, distance, punctuality and delays.
- **Flight lookup** — Use your own VariFlight MCP or AeroDataBox credentials to fill in times, terminals and aircraft details. You can also add missing airports and airlines manually.
- **Backups** — FlightLog keeps up to 40 local backups. On iOS you can restore a backup, import or export JSON, and export an Excel itinerary. Export JSON before changing your signing identity or app identifier.

![Flights between PEK and SHA in the desktop route sidebar](docs/en/drawer.png)

On desktop, open a flight to inspect its details. Press Esc to return to the same place in the list and again to close the sidebar.

## Installation

Choose a file from the [latest release](https://github.com/henry-ji/flightlog/releases/latest). Use the included SHA256SUMS.txt to verify your download.

| Platform | File | How to install |
| --- | --- | --- |
| macOS 14+ on Apple Silicon | [FlightLog-3.0.1-mac-arm64.dmg](https://github.com/henry-ji/flightlog/releases/download/v3.0.1/FlightLog-3.0.1-mac-arm64.dmg) / [FlightLog-3.0.1-mac-arm64.zip](https://github.com/henry-ji/flightlog/releases/download/v3.0.1/FlightLog-3.0.1-mac-arm64.zip) | Open the DMG or extract the ZIP and move the native app to Applications. It is not Developer ID signed or notarized. |
| Windows 10/11 x64 | [FlightLog-3.0.1-windows-x64-setup.exe](https://github.com/henry-ji/flightlog/releases/download/v3.0.1/FlightLog-3.0.1-windows-x64-setup.exe) | Run the unsigned Tauri NSIS installer. Microsoft Edge WebView2 is required. |
| Android 10+ | [FlightLog-3.0.1-android.apk](https://github.com/henry-ji/flightlog/releases/download/v3.0.1/FlightLog-3.0.1-android.apk) | Install the signed APK. Export your JSON backup before uninstalling a debug build. |
| iOS 17+ | [FlightLog-3.0.1-ios.ipa](https://github.com/henry-ji/flightlog/releases/download/v3.0.1/FlightLog-3.0.1-ios.ipa) | Sign the unsigned IPA with AltStore or Sideloadly, or build from source in Xcode. |
| Desktop browser | [FlightLog-3.0.1-pc-browser.zip](https://github.com/henry-ji/flightlog/releases/download/v3.0.1/FlightLog-3.0.1-pc-browser.zip) | Extract the archive and run the local server with Python 3. |

### Windows

Build the Tauri 2 client from source with `npm.cmd run dist:windows`. The [Windows guide](windows/README.md) covers prerequisites, testing, local backups and migration from JSON.

### Browser setup

Run the following command in the extracted folder, then visit [the local app](http://127.0.0.1:8321). Keep the terminal open while using FlightLog.

```sh
python3 serve.py
```

The server listens on the loopback interface only. It serves the interface, saves data to disk and proxies lookup requests. The native macOS, iOS, Android and Windows apps run independently.

## Optional sync

In settings, connect GitHub with a personal access token that can access your private data repository. Create or select a private repository such as `flightlog-data`, then enable automatic sync on each device. FlightLog merges flights by ID and update time and propagates deletions. Enter lookup credentials separately on each device.

## Build and test

```sh
npm ci
npm start # local browser server
npm test
npm run test:ui # requires Microsoft Edge
./mac/package.sh # native DMG and ZIP
./mac/build.sh # native Apple silicon app
swift test --package-path ios
./package.sh
```

For iOS, open `ios/FlightLog.xcodeproj` in Xcode 26 or later, select your team under Signing & Capabilities and run on your device. The packaging script creates the macOS archives and an unsigned IPA in `dist/` on a Mac with Xcode installed.

The browser and Windows Tauri client share `index.html`, `styles.css` and `js/`. The native iOS app lives in `ios/FlightLog/`; the native macOS client is in `mac/` and shares Swift flight logic. After updating the built-in desktop airport or airline catalog, run `node ios/Tools/catalog.cjs` to regenerate the iOS catalog.

## Privacy and credits

FlightLog has no telemetry and requires no FlightLog account. The offline globe uses bundled [Natural Earth](https://www.naturalearthdata.com/about/terms-of-use/) land data. Online maps, flight lookups and logo downloads contact their respective providers. Sync sends your log, custom entries and shared preferences to your private repository. API keys and tokens stay on the device and are excluded from flight exports and sync.

Desktop maps use [Leaflet](https://leafletjs.com/) and Esri tiles. Flight lookup uses VariFlight MCP and AeroDataBox via RapidAPI, subject to each provider’s terms. Airline logos come from the Kiwi CDN and belong to their respective owners.

## License

MIT, excluding third-party assets and airline trademarks.
