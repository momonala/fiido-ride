# Fiido Ride

An iOS app for the Fiido C21 e-bike. It talks to the bike over Bluetooth, shows a riding HUD, logs every frame of telemetry to an on-phone database, keeps the assist level in Eco above a set speed (Auto-Eco) and can switch the bike on and off as you walk up to it or away from it. Each finished ride uploads to [Incognita](https://github.com/momonala/incognita), and the Mac pulls rides from there into SQLite.

The bike's hardware mods (tail light) live in [momonala/fiido-c21](https://github.com/momonala/fiido-c21).

<p>
  <img src="docs/screenshots/ride-screen.png" width="260" alt="Live screen" align="top">
  <img src="docs/screenshots/day.png" width="260" alt="A day's rides: summary, route and charts" align="top">
  <img src="docs/screenshots/settings.png" width="260" alt="Settings" align="top">
</p>

## Quick start

```bash
brew install xcodegen
ios-app/scripts/deploy.sh
```

This runs `ios-deploy run fiido`, from `~/code/projects/iOS-App-Deploy`: it regenerates the Xcode project, builds a Release and installs it over Wi-Fi. Add `--launch` to open the app too. The install expires after about a year; the iOS App Deploy menu bar app warns 30 days before.

For development, `cd ios-app && xcodegen generate && open FiidoRide.xcodeproj`. New Swift files under `FiidoRide/` are picked up automatically (synced folder); only `project.yml` changes need a regenerate.

On first launch, allow Bluetooth and location, and set location to "Always" in iOS Settings so GPS can start with the phone in a pocket. Close the official Fiido app first: the bike accepts only one Bluetooth connection at a time.

Ride upload needs the Incognita data API's host and token in a `.env` in the repo root (the token is Incognita's `TRACE_API_TOKEN`):

```bash
cat > .env <<EOF
TRACE_HOST=trace.mnalavadi.org
TRACE_API_TOKEN=<Incognita's TRACE_API_TOKEN>
EOF
```

Pull uploaded rides into `data/fiido.sqlite` (needs `ssh pi-cloud`):

```bash
sync/sync.sh
```

Protocol and rule tests run on the Mac:

```bash
cd ios-app/FiidoKit && swift test
```

## How it works

The phone talks to the bike over Bluetooth, like the official Fiido app. It reads speed, distance, battery and assist level, and sends commands back: assist level, power and light. Every ride is saved on the phone with its GPS track and uploaded to Incognita, where the Mac picks it up.

```mermaid
flowchart LR
    bike["Fiido C21"]
    subgraph phone["iPhone"]
        hud["Live screen"]
        auto["Auto-Eco and<br/>auto power"]
        log["Ride log<br/>with GPS"]
    end
    incognita[("Incognita<br/>on the Pi")]
    mac[("Mac<br/>SQLite")]
    bike -- "speed, distance,<br/>battery, level" --> phone
    phone -- "assist level,<br/>power, light" --> bike
    log -- "upload" --> incognita
    incognita -- "sync.sh" --> mac
```

### Live screen

A handlebar display. The big number is speed in km/h (or mph, see Settings → Display → Units), with the clock above it and a short speed trace below it, drawn in the assist mode's colour. Top right, from the top: the Bluetooth link and its signal strength, the phone's battery, the weather (an icon for sun, cloud, rain and so on, the temperature and this hour's chance of rain, as in "6° · 40%"), today's distance with the distance ridden on this charge ("15 · 26 km"), and the range ("45/71 km": km left until empty, out of the total this charge should give you, km ridden since the charge plus km left). The range row lines up with the bottom of the clock. At the bottom are the assist selector, Auto-Eco, Eco and Normal (long-press for Off, Sport, Turbo and Turbo+), and the bike's battery % (grey when it's the last reading, with the bike off or out of reach). The light is left to the bike's own button and [Light after dark](#light-after-dark). Power is in the top-left corner.

Tap the top-right panel to expand it: the same live values, larger and with titles. A bubble points it out until you first open it.

The battery % is finer than the bars on the bike's own display. It dips under load and recovers at rest, so treat range as an estimate.

The first time you open Settings, a short sheet explains Auto-Eco, auto power and the default startup mode. The info icon next to each one shows its page again.

### Auto-Eco

Normal assist gets you from a stop up to speed; Eco is enough to cruise. Auto-Eco, the default, switches between the two for you.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Normal: bike on, slow
    [*] --> Eco: bike on, fast
    Normal --> Eco: held above the Eco speed
    Eco --> Normal: held below the Normal speed
    Eco --> Boost: double-tap the screen
    Normal --> Boost: double-tap the screen
    Boost --> Normal: after a few seconds
    Normal --> Manual: level changed on the bike
    Eco --> Manual
    Boost --> Manual
    Manual --> Normal: tap Auto-Eco
```

- **Boost**, for overtaking: double-tap anywhere above the assist selector, except the top-right panel, and you get Normal for 10 seconds at any speed. It starts with a burst of light from the speed; while it runs, lightning crackles out from the centre, thinning as the time runs out.
- Change level on the bike's own display and Auto-Eco steps aside until you tap Auto-Eco again.
- With Auto-Eco on, switching the bike on in Sport or Turbo drops it straight to Normal or Eco.
- **Default startup mode** (Settings → Bike) is set each time the bike switches on: Auto-Eco (the default), Last used, or a fixed level. It also applies when the app connects to a bike that is already on and no ride is being recorded, but never to a bike that isn't yours.
- Both speeds are set in Settings → Auto-Eco.

### Auto power

Off by default (Settings → Power). Walk away from the parked bike and it switches off; come back and it switches on. The app judges distance by Bluetooth signal strength, against the "On/off at" setting. Near home, a spot you set in Settings → Power, it waits until you're closer before switching on, so walking past the garage doesn't wake the bike. Turn on Notifications to get one for each switch. It needs the app running, and iOS can suspend it between rides.

### Light after dark

On by default (Settings → Bike). Switch the bike on after sunset and the light comes on too.

### Speed Unlock

Settings → Bike. Removes the 25 km/h limit, which can make the bike illegal on public roads.

### Rides

A ride starts when the bike is switched on and ends a couple of minutes after it's switched off. A ride that went nowhere is dropped. The Rides tab groups rides by day or by charge, or lists them one by one. Each opens to:

- a summary: distance, time, speed, climb and descent, battery used per km with the range that implies, and time in each assist level
- the route on a map
- charts of speed (time spent at each speed per assist level, or speed over time), battery (against distance or time) and altitude. Swipe between chart pages, pinch to zoom along the x axis, double-tap to reset.

The Stats segment totals a month, a year or all time; the arrows step back through earlier months or years. It shows distance against the same stretch of the previous period, rides, days and time ridden, speed, climb, charges, range on a full charge, cycles used and the split of time between Eco and Normal. Below that come a chart of distance per day or month, a map of the period's rides (rebuilt ones lighter; tap it to pan and zoom), then charts of range per charge with a trend line (one dot for each charge that used at least 20% of the battery), the running battery-cycle total from the odometer card and, last, range per charge against the air temperature it was ridden in, with how many km each degree is worth. A charge's temperature is the average over its rides, weighted by distance.

Stats also counts rides from before the app, rebuilt from the phone's GPS (see [Rebuilt rides](#rebuilt-rides)). They add to distance, rides, days, time, climb and speed (their top speed comes from GPS, so it's less exact), and show as lighter bars in the distance chart. They have no battery or assist data, so the separate battery card (charges, full charge, cycles and the Eco/Normal split) and the battery charts use recorded rides only. They don't appear in the Rides, Days or Charges lists.

### Odometer card

Settings has an odometer card that's specific to this bike. It was bought used, and its display, which holds the odometer, was later replaced, so the display's own reading undercounts. The card adds the old display's last reading to the current one for the bike's real total, and subtracts the total at purchase for the distance ridden since. On another bike, leave both values unset (see Configuration) and the card simply shows the display's reading.

Below that, the card estimates battery cycles: every percent the battery has discharged, divided by 100. Recorded rides count the battery they used. Every other km on the odometer (before the first recorded ride, between rides, and since the last one) counts at your own rate: battery used per assisted km over the recorded rides. The battery reading sags under load and in the cold and recovers at rest, so a ride's use runs from its start to the next ride's start, unless the bike was charged in between; that applies to the recorded rides' own count too. Km before the first recorded ride instead count at 50 km per charge (`beforeAppKmPerCharge` in `AppSettings.swift`), the range measured over the summer those rebuilt rides were ridden in; the fitted rate comes from recent rides, which in winter run far shorter. Next to the total, the card shows that rate as km on a full charge.

### Another bike

On first launch, pick your bike from the list of Fiidos in range; the strongest signal (closest to 0 dBm) is likely the nearest. The app connects only to that one from then on. To use a different bike, open Settings → Connection → Bike → "Change bike" and pick it. The app then asks which it is:

- **Ride without recording**, for someone else's bike: no rides are recorded or uploaded, and Auto-Eco, auto power and the light stay off. "Disconnect", then "Connect", goes back to your own bike.
- **This is my bike** saves it in place of the old one. Earlier rides are kept, but rides aren't separated by bike.

### Upload

Each ride uploads to Incognita when it closes, once its temperature has been looked up, so the upload carries `temperature_c`. If the lookup fails, uploads wait for the next run where it succeeds. In the Rides list, a grey cloud marks a ride still waiting to upload, for example after a ride with no signal, and a green cloud with a check marks one that's on Incognita; the app tries again on every launch and every return to the foreground. A ride without GPS isn't uploaded. `sync/sync.sh` then pulls the uploaded rides into `data/fiido.sqlite` on the Mac. Settings → Data → "Export CSV" shares the phone's rides as CSV files instead.

## Technical details

### Bluetooth protocol

The bike's BMS speaks the protocol reverse-engineered in [dzikus/esphome-fiido-bms](https://github.com/dzikus/esphome-fiido-bms) (`PROTOCOL.md`), and the C21 matches it. The app writes poll frames (`46 64 55 <len> <register> <xor>`) to characteristic `…FFE2` and reads replies from `…FFE1`. While riding it polls status and pedal energy once a second, and motor, battery, controller, display version and speed limit less often. With the bike off it polls slowly, and faster while auto power waits for you to come back.

A reply counts as the answer to a known poll only if its length matches that poll, because discovery blocks reuse register numbers (block `0x60` is also the display's version register).

#### Register map

The bike exposes one flat 256-byte register map: a poll may start at any address with any length and returns that slice. 240 of the 256 bytes never changed across two rides and a charge. Decoded on the C21, beyond `PROTOCOL.md`:

| Address | Meaning |
|---|---|
| `0x24` | Battery as the display's bars: coarse steps, 90 when full, never 100 |
| `0x3C` | Speed limit setting in km/h: 6, 25, or 100 for none |
| `0x3E–0x3F` | Max speed, 0.1 km/h, kept between rides |
| `0x40–0x41` | Average speed including stops, 0.1 km/h |
| `0x53–0x56` | Second copy of the odometer |
| `0x7D–0x7E` | Battery capacity, 11.6 Ah |
| `0x7F–0x80` | Battery voltage, a fixed 36.0 V (nameplate, not measured) |
| `0x9B–0x9C` | Wheel diameter, 28.0″ |
| `0x9D–0x9E` | Battery %, 1 % steps (documented upstream as motor temperature) |
| `0x9F–0xA0` | Rated power, 350 W |
| `0xD4–0xE3` | ASCII text, includes `Fiido_C21` |

The app's battery % is `0x9D–0x9E`, in the motor poll. It reads 100 on a full battery and sags under load. `0x24` is exported as `battery_bars` and not shown.

Range left is the current battery % divided by the battery used per km since the last charge (the same charge detection as the Rides tab); the charge's total adds the km ridden since that charge. The rate needs 1 km and 1 % of riding on the charge; until then, including right after charging, the previous charge's rate stands in. The C21's capability bits (STATS `0x2D–0x34`) claim a torque sensor but no energy meter, battery current sensor or battery data link. Torque, cadence, controller temperature and controller current read 0 while riding, and battery current, voltage and Wh look like placeholders, so the app shows none of them. They're still recorded and exported.

Two quirks: the odometer only keeps whole kilometres across a power cycle (x.6 km comes back as x.0 km), and the displayed speed reads about 3.7 % above GPS while distance looks right.

#### Writes

On/off settings are bits inside a register, so the app writes the whole register back with only that bit changed.

| Action | Register | Example |
|---|---|---|
| Assist level | `0x26` | Eco: `46 64 AA 01 26 01 AE` |
| Power (bit 7) | `0x27` | Off when it reads `A1`: `46 64 AA 01 27 21 8F` |
| Light (bit 3) | `0x27` | |
| Speed limit | value in `0x3C`, flags `0x2C` bit 7 and `0x27` bit 5 | |

Power on works because the C21 keeps answering Bluetooth while off. The app only sends power off at 0 km/h.

### Recording

- A ride opens when the controller switches on and closes after a grace period with the controller off or the bike silent.
- Every frame is stored raw in SwiftData along with every GPS fix. Decoding happens on read, so a protocol fix applies to old rides too.
- A ride whose odometer never moved is deleted on close, frames and GPS included.
- Each poll cycle also reads one 16-byte block of the register map (`46 64 55 10 <block> <xor>`, blocks `0x00`–`0xF0`), so rides record undocumented registers.
- Export writes `telemetry.csv` (one decoded row per status frame), `frames.csv` (raw hex, lossless) and `gps.csv`.

### Auto-Eco rule

- A hold time and a gap between the two speeds stop it flapping around one speed.
- Every level it sets is written to the bike and confirmed from the next status reading. A write the bike ignores is sent once more, then Auto-Eco gives up.
- With the bike already in Eco or Normal at switch-on, Auto-Eco keeps that level until the speed rule says otherwise. From Off, Sport or Turbo it writes the right level at once.
- Boost is a state of the same rule: it writes Normal and holds it for `boostDuration`, ignoring speed. If a speed-rule write is still unconfirmed, the boost takes it over, so Auto-Eco survives whichever write lands first. It needs Auto-Eco, a live link and the bike on.
- The rule is `AutoEco` in FiidoKit; speeds and timings live in [`AutoEcoConfig`](ios-app/FiidoKit/Sources/FiidoKit/AutoEco.swift).

### Auto power rule

The app reads the link's signal strength (RSSI) every poll; the Live screen shows it next to the Bluetooth icon. "On/off at" separates near from away. Near home, switching on uses the stricter "On at home at" instead; it can't be set weaker than "On/off at". Switching on needs a few readings in a row at or above the threshold, so one stray strong reading can't trigger it. Settings → Power shows the rule's state.

| State | Meaning | Next |
|---|---|---|
| Waiting | Bike off but not Away, or on and not yet near or moved since switch-on | Armed once the signal reaches the threshold or the bike moves |
| Armed | Walk-away check active | Leaving when below the threshold at 0 km/h |
| Leaving | Below the threshold, counting | Switching off once it stays below |
| Switching off | Off command sent (the bike doesn't acknowledge writes) | Away when the bike reports off; one resend, then give up |
| Away | Off because you left: auto-off, the link dropped for a while, or the signal read below the threshold twice in a row while off. Also the state when the app starts | Switch on once the signal reaches the threshold (the home one near home) |

- **Home:** "Set home here" saves a GPS fix on the phone. Close to it, switch-on uses the home threshold; switch-off is unchanged. The check uses iOS's last known position, usually where the last ride ended, so in practice it means "the bike is parked at home".
- A disconnect the app asked for, or switching the bike off by hand while staying near it, never leads to an auto-on. Walking away after a manual switch-off does count as Away. Starting the app next to a switched-off bike switches it on.
- If you come back near the bike, or it moves, before a missed off command is resent, the resend is cancelled and the rule is Armed again.
- With Notifications on (off by default), a switch-off posts one notification once the bike reports off (with the signal that triggered it), or one saying it didn't switch off after the resend. Switch-on posts one when the command is sent.
- Notifications show even with the app open. Permission is requested when Notifications is turned on.
- Thresholds and timings live in [`AutoPowerConfig`](ios-app/FiidoKit/Sources/FiidoKit/AutoPower.swift).

### Sunset calculation

On an off-to-on switch, the app turns the light on if the sun is below −0.833° (the standard sunset elevation) at the phone's last known position. `Sun` in FiidoKit computes it on the phone. Connecting to a bike that's already on leaves the light alone.

### Ride grouping and charts

- A charge group starts at each ride that began well above where the previous ride ended. The level recovers several points at rest after a hard or cold ride, so a small jump isn't a charge.
- Battery "used" for a day or charge is the sum over its rides, so charging between rides doesn't hide it. A ride that ends higher than it started counts as 0.
- Time per assist level, and the speed curves, count only time moving: Auto-Eco sits in Normal at a standstill.
- Each speed curve spreads every reading over a small speed band, in minutes per km/h, so its area is the time spent in that level.
- Climb and descent come from GPS altitude, smoothed over recent fixes and ignoring small swings.
- Day and charge charts are averaged down to a fixed number of points.

### Upload internals

The app posts each closed ride to Incognita's Overland endpoint, `POST https://<TRACE_HOST>/dump`, with the token as a bearer header. Incognita sees the `fiido_ride` field and keeps the body whole, gzipped, at `incognita_raw_data/fiido_rides/<ride id>.json.gz`. It loads the ride summary and GPS fixes into its own `fiido_rides` and `fiido_gps` tables, and keeps them out of its phone GPS history, which already has the ride. The body is built by `RideUpload` in FiidoKit:

- `locations`: every GPS fix as an Overland point, tagged `"motion": ["cycling"]`. `timestamp` is whole seconds and `speed` is in m/s, as in Overland; `fiido_time` keeps the exact time.
- `fiido_ride`: the ride summary and every raw frame as `[time, register, payload hex]`.

Incognita names the file after the ride ID, so re-sending a ride is skipped there, and the app marks a ride uploaded (`Ride.uploadedAt`) only on a 200.

`sync/sync.sh` copies the ride files changed on the Pi since the last pull to `data/rides/` as JSON, and `fiido-convert` (in FiidoKit) rebuilds `data/fiido.sqlite` from that folder. The SQLite file has tables `rides`, `frames` (register as `0x..` text, raw payload blobs), `gps` and `telemetry` (decoded like `telemetry.csv`). Times are ISO 8601 UTC text.

### Weather

The HUD asks [Open-Meteo](https://open-meteo.com) (free, no account or key) for the current temperature, a weather code and this hour's chance of rain. It refreshes periodically while the Live screen is open, and retries more often until the first answer, using the phone's last known position rounded to 2 decimals (about 1 km) before it leaves the phone. Logic and the code-to-icon mapping are `Weather` in FiidoKit.

Each closed ride also gets the air temperature at its start, from Open-Meteo's historical forecast (`TemperatureHistory` in FiidoKit), which reaches back to 2022, so older rides are filled in too. The request sends where the ride started rounded to 1 decimal (about 10 km). A ride without GPS uses the phone's last known location when the ride began, or has no temperature if there was none. A ride whose temperature couldn't be fetched is tried again the next time the app comes to the foreground. Rides uploaded before the app looked temperatures up get theirs on Incognita from its `backfill_fiido_temperature` script, which looks them up the same way.

### Background

The `bluetooth-central` and `location` background modes keep the app alive while a ride is open. GPS runs then, and that's what keeps polling and Auto-Eco going with the phone locked. If iOS ends the app in the background, Bluetooth state restoration relaunches it when the bike connects, unless the app was swiped away.

## Rebuilt rides

`imputation/` finds rides from before the app in Trace's GPS points and fits their distances to the odometer. It goes by speed, place and stops, not the phone's motion label, which calls most e-bike riding `automotive`. The thresholds are the constants at the top of [`imputation/rides.py`](imputation/rides.py); the steps:

- **Cut into trips:** a long enough stop ends a trip; `walking` and `running` points count as stops.
- **Keep the bike-like ones:** inside Berlin, never faster than the bike goes, a cycling moving speed, enough time at a steady riding pace, and not too short.
- **Follow the bike:** keep the set of trips with the most km where each starts close to where the last one ended. A trip too slow or unsteady to count by itself, but fast enough at times to be cycling, still counts if it fills a gap in that chain exactly.
- **Fit to the odometer:** scale each display's rides to what that display moved, giving each ride the bike-total odometer at its start and end, then add climb with the app's own `Elevation` method on GPS altitude.

`score.py` runs the same detection over the weeks the app recorded and compares it with the app's rides; the report includes that comparison.

To rebuild, from `imputation/`:

1. Export the GPS points from the Pi to `data/imputation/trace.csv.gz`:

   ```bash
   ssh pi-cloud 'cd /home/mnalavadi/incognita && sqlite3 -csv -header data/geo_data.db "SELECT timestamp, lat, lon, speed, altitude, horizontal_accuracy, motion FROM overland WHERE timestamp >= \"<purchase date>\" ORDER BY timestamp" | gzip' > ../data/imputation/trace.csv.gz
   ```

2. Create `data/imputation/settings.json` with `purchase_date` and `display_swap_date`. The odometer readings come from `ios-app/Local.xcconfig` (see [Configuration](#configuration)), so they match the odometer card.
3. Run `uv run python report.py`. It writes `data/imputation/report.html` (a map of every kept and rejected trip, plus the checks against the odometer) and `ios-app/FiidoRide/RebuiltRides.json`, which carries each ride's thinned track for the Stats map.
4. Copy `RebuiltRides.json` to the machine that builds the app, and build. Both that file and `data/` are gitignored, because this repo is public: a build without the file just has no rebuilt rides.

Tests: `uv run pytest`.

## Configuration

- **`.env`** (repo root, gitignored): `TRACE_HOST` and `TRACE_API_TOKEN`, as in Quick start. `ios-app/Config.xcconfig` includes it, so the app build picks them up; without them the app doesn't upload. Gotchas: because of that include, use plain `KEY=value` lines only, since a `#` comment line breaks the build, and give a host, not a URL, since `//` starts an xcconfig comment.
- **In-app settings** are stored in `UserDefaults`; the keys and defaults are in [`AppSettings.swift`](ios-app/FiidoRide/AppSettings.swift). Rule defaults come from FiidoKit ([`AutoEcoConfig`](ios-app/FiidoKit/Sources/FiidoKit/AutoEco.swift), [`AutoPowerConfig`](ios-app/FiidoKit/Sources/FiidoKit/AutoPower.swift)).
- **Bike-specific values:** `ios-app/Local.xcconfig`, gitignored so they stay out of this public repo:
  - `BIKE_SERIAL = <number>`. The Serial row in Settings starts with it and can be edited there.
  - `PURCHASE_ODOMETER_KM` (bike total when you bought it) and `OLD_DISPLAY_KM` (the old display's reading, if the display was ever replaced), for the odometer card: bike total = old display + current display; "Mine" = bike total − purchase reading. Each counts as 0 when unset.
- **App icon:** the committed icon was made from a bike photo that isn't in the repo. To make one from your own photo, from `ios-app/`: `uv run design/make_icon.py <photo>.png FiidoRide/Assets.xcassets/AppIcon.appiconset/icon-1024.png`.

## Project structure

```
.
├── ios-app/
│   ├── project.yml              XcodeGen spec; .xcodeproj and Info.plist are generated, not committed
│   ├── Config.xcconfig          includes Local.xcconfig and ../.env
│   ├── scripts/deploy.sh        build and install on the iPhone
│   ├── design/make_icon.py      app icon from your own bike photo (see Configuration)
│   ├── FiidoKit/                Swift package, no Bluetooth or UI code
│   │   ├── Sources/FiidoKit/    frames, register decoding, telemetry rows, Auto-Eco and auto power
│   │   │                        rules, sun position, elevation and speed-density maths
│   │   ├── Sources/FiidoConvert/  fiido-convert: pulled ride files → SQLite
│   │   └── Tests/FiidoKitTests/ tests against a real C21 capture
│   ├── FiidoRideWidgets/        lock screen widget: a bike icon that opens the app
│   └── FiidoRide/               the app
│       ├── Bike/                CoreBluetooth connection and poll loop, location tracker
│       ├── Storage/             SwiftData models, day/charge grouping, ride recorder, CSV export, upload
│       └── Views/               RideView, RidesView, SettingsView (one per tab) and Shared
├── imputation/                  rebuild pre-app rides from Trace GPS (Python, uv)
├── sync/sync.sh                 pull uploaded rides from the Pi and convert them
└── data/                        gitignored: pulled rides and the database; holds GPS tracks, never committed
```
