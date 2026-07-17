# CubeAura

macOS app for the [AirCube](https://github.com/StuckAtPrototype/AirCube) air quality sensor.

[<img src="docs/mac-app-store-badge.png" alt="Download on the Mac App Store" height="40">](https://apps.apple.com/us/app/cubeaura/id6786400363?mt=12)

Plug the AirCube in over USB and CubeAura reads everything it reports: temperature, humidity, eCO2, TVOC, and its three air quality indices. The dashboard uses the same color the device puts on its LED, so what's on screen matches the light on your desk.

![CubeAura](docs/screenshots/CubeAura-1.png)

## Features

- Live readings, with a summary in the menu bar
- Charts you can hover for exact values, drag to get stats (min, max, mean, std dev, rate of change), zoom, pan, and smooth
- Linear fit with slope and R2
- Reads the AirCube's own 7-day history off the device
- Session recordings you can name, pause, resume, or schedule
- Export to CSV, a spreadsheet with a chart, or an image
- Sets LED brightness and sensor cadence, and clears stored history

## Screenshots

<img src="docs/screenshots/CubeAura-2.png" width="49%"> <img src="docs/screenshots/CubeAura-3.png" width="49%">
<img src="docs/screenshots/CubeAura-4.png" width="49%"> <img src="docs/screenshots/CubeAura-5.png" width="49%">
<img src="docs/screenshots/CubeAura-6.png" width="49%"> <img src="docs/screenshots/CubeAura-7.png" width="49%">
<img src="docs/screenshots/CubeAura-8.png" width="49%">

## Building

Requires macOS 14 or later and the Swift 6 toolchain.

```
./build_app.sh
open CubeAura.app
```

`swift test` runs the tests. `swift run AuraProbe` prints live readings in the terminal.

## Privacy

No account, no network, no tracking. Readings stay on your Mac. [Full policy](https://ryleighnewman.github.io/cubeaura/privacy).

## License

MIT, see [LICENSE](LICENSE).

AirCube is made by [StuckAtPrototype](https://github.com/StuckAtPrototype/AirCube). CubeAura is a separate, unofficial app.

## About

I built CubeAura because I fell in love with the AirCube. It's a tool I use every day for my startup, mostly to make sure the air in the house is safe while I'm 3D printing. I wanted a real Mac app for it, so I built one.

If you ever need support with the app, you can reach me at [ryleighnewman.com](https://ryleighnewman.com).
