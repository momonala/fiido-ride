"""Find the rides from before the app, score the method on the app's rides, and write an HTML report with a map,
plus the file the app bundles for its Stats."""

import html
import json
from dataclasses import dataclass
from datetime import UTC, datetime

import numpy as np
import pandas as pd
import requests

import rides
from config import APP_BUNDLE_FILE, DATA, TRACE_POINTS, Settings, app_rides
from score import Score, score

TZ = "Europe/Berlin"
MAP_POINTS_PER_TRIP = 80


def local(t: float) -> pd.Timestamp:
    return pd.Timestamp(t, unit="s", tz="UTC").tz_convert(TZ)


def temperatures(found: list[rides.Trip]) -> list[float]:
    """Open-Meteo's historical forecast at each ride's start, one request per place rounded to 1 decimal."""
    places: dict[tuple[float, float], list[int]] = {}
    for i, trip in enumerate(found):
        lat, lon = trip.first
        places.setdefault((round(lat, 1), round(lon, 1)), []).append(i)
    celsius = [0.0] * len(found)
    for (lat, lon), indices in places.items():
        starts = [found[i].start for i in indices]
        response = requests.get(
            "https://historical-forecast-api.open-meteo.com/v1/forecast",
            params={
                "latitude": f"{lat:.1f}",
                "longitude": f"{lon:.1f}",
                "hourly": "temperature_2m",
                "start_date": pd.Timestamp(min(starts), unit="s").date().isoformat(),
                "end_date": pd.Timestamp(max(starts), unit="s").date().isoformat(),
                "timezone": "GMT",
                "timeformat": "unixtime",
            },
            timeout=30,
        )
        response.raise_for_status()
        hourly = response.json()["hourly"]
        hours = np.array(hourly["time"], dtype=float)
        values = np.array([np.nan if v is None else v for v in hourly["temperature_2m"]], dtype=float)
        known = ~np.isnan(values)
        for i in indices:
            celsius[i] = float(np.interp(found[i].start, hours[known], values[known]))
    return celsius


def odometers(
    gps_km: np.ndarray, before_swap: np.ndarray, settings: Settings, new_display_at_app_km: float
) -> tuple[np.ndarray, np.ndarray]:
    """Bike-total odometer at each ride's start and end, oldest ride first. Each display's rides are scaled to what
    that display moved: the old one from purchase to its final reading, the new one from 0 to the first app ride."""
    stretches = [
        (before_swap, settings.purchase_odometer_km, settings.old_display_km),
        (~before_swap, settings.old_display_km, settings.old_display_km + new_display_at_app_km),
    ]
    start_km = np.zeros(len(gps_km))
    end_km = np.zeros(len(gps_km))
    for rows, first, last in stretches:
        km = gps_km[rows]
        if len(km) == 0:
            continue
        ends = first + np.cumsum(km) * (last - first) / km.sum()
        end_km[rows] = ends
        start_km[rows] = np.r_[first, ends[:-1]]
    return start_km, end_km


def iso(t: float) -> str:
    return datetime.fromtimestamp(round(t), UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


def track(trip: rides.Trip) -> list[list[float]]:
    moving = trip.moving
    step = max(1, len(moving) // MAP_POINTS_PER_TRIP)
    kept = pd.concat([moving.iloc[::step], moving.iloc[[-1]]])
    return [[round(lat, 5), round(lon, 5)] for lat, lon in zip(kept["lat"], kept["lon"], strict=True)]


@dataclass(frozen=True)
class Report:
    settings: Settings
    table: pd.DataFrame
    """One row per rebuilt ride, oldest first."""
    old_display_km: float
    new_display_km: float
    scored: Score
    bridge_count: int
    breaks: list[tuple[rides.Trip, rides.Trip]]
    rejected: list[rides.Trip]
    map_trips: list[dict]

    @property
    def gps_before_swap(self) -> float:
        return float(self.table.loc[self.table["before_swap"], "gps_km"].sum())

    @property
    def gps_after_swap(self) -> float:
        return float(self.table.loc[~self.table["before_swap"], "gps_km"].sum())


def main() -> None:
    settings = Settings.load()
    points = rides.load(TRACE_POINTS)
    truth = app_rides()
    first_app_ride = truth.iloc[0]

    purchase = pd.Timestamp(settings.purchase_date, tz=TZ).timestamp()
    pre = points[(points["t"] >= purchase) & (points["t"] < first_app_ride["start"])]
    found, bridges, breaks = rides.find(pre)
    bridge_ids = {id(t) for t in bridges}

    table = pd.DataFrame(
        {
            "t_start": [t.start for t in found],
            "t_end": [t.end for t in found],
            "start": [local(t.start) for t in found],
            "minutes": [(t.end - t.start) / 60 for t in found],
            "gps_km": [t.km for t in found],
            "moving_kmh": [t.moving_kmh for t in found],
            "max_kmh": [t.max_kmh for t in found],
            "climb_m": [t.climb_m for t in found],
            "temperature_c": temperatures(found),
            "slow_bridge": [id(t) in bridge_ids for t in found],
        }
    )
    table["before_swap"] = table["start"].dt.date < settings.display_swap_date
    start_km, end_km = odometers(
        table["gps_km"].to_numpy(), table["before_swap"].to_numpy(), settings, first_app_ride["start_odometer_km"]
    )
    table = table.assign(start_odometer_km=start_km, end_odometer_km=end_km, km=end_km - start_km)
    write_app_file(table, found)

    rejected = [t for t in rides.trips(pre) if t.rejection() and t.km >= rides.MIN_KM]
    map_trips = [
        {
            "kind": "bridge" if id(t) in bridge_ids else "ride",
            "label": f"{local(t.start):%a %d %b %H:%M}, {km:.1f} km",
            "path": track(t),
        }
        for t, km in zip(found, table["km"], strict=True)
    ] + [
        {
            "kind": "rejected",
            "label": f"{local(t.start):%a %d %b %H:%M}, {t.km:.1f} km: {t.rejection()}",
            "path": track(t),
        }
        for t in rejected
    ]
    out = DATA / "imputation" / "report.html"
    out.write_text(
        page(
            Report(
                settings=settings,
                table=table,
                old_display_km=settings.old_display_km - settings.purchase_odometer_km,
                new_display_km=float(first_app_ride["start_odometer_km"]),
                scored=score(points, truth),
                bridge_count=len(bridges),
                breaks=breaks,
                rejected=rejected,
                map_trips=map_trips,
            )
        )
    )
    print(out)
    print(APP_BUNDLE_FILE)


def write_app_file(table: pd.DataFrame, found: list[rides.Trip]) -> None:
    """What the app's Stats count and map: when, the bike-total odometer, climb, top speed and a thinned track."""
    APP_BUNDLE_FILE.write_text(
        json.dumps(
            [
                {
                    "start": iso(row.t_start),
                    "end": iso(row.t_end),
                    "startOdometerKm": round(row.start_odometer_km, 2),
                    "endOdometerKm": round(row.end_odometer_km, 2),
                    "climbMeters": None if pd.isna(row.climb_m) else round(row.climb_m),
                    "maxSpeedKmh": round(row.max_kmh, 1),
                    "track": track(trip),
                }
                for row, trip in zip(table.itertuples(), found, strict=True)
            ],
            indent=1,
        )
    )


def pct(value: float, target: float) -> str:
    return f"{value / target - 1:+.1%}"


def page(r: Report) -> str:
    t = r.table
    months = t.groupby(t["start"].dt.strftime("%Y-%m"))["km"].agg(["count", "sum"])
    max_month = months["sum"].max()
    month_rows = "".join(
        f'<div class="m">{m}</div><div class="bar" style="width:{s / max_month * 100:.0f}%"></div>'
        f'<div class="num">{s:.0f} km · {int(c)} rides</div>'
        for m, (c, s) in months.iterrows()
    )
    reasons = "".join(
        f"<tr><td>{html.escape(reason)}</td><td class='num'>{n}</td></tr>"
        for reason, n in pd.Series([str(trip.rejection()) for trip in r.rejected]).value_counts().items()
    )
    breaks = "".join(
        f"<tr><td><a href='#' data-from='{json.dumps(a.last)}' data-to='{json.dumps(b.first)}'>"
        f"{local(a.end):%a %d %b %H:%M} to {local(b.start):%a %d %b %H:%M}</a></td>"
        f"<td class='num'>{rides.metres(*a.last, *b.first):,.0f} m</td></tr>"
        for a, b in r.breaks
    )
    ride_rows = "".join(
        f"<tr><td>{row.start:%a %d %b %Y %H:%M}</td><td class='num'>{row.minutes:.0f}</td><td class='num'>{row.km:.1f}</td>"
        f"<td class='num'>{row.start_odometer_km:.1f}</td>"
        f"<td class='num'>{row.moving_kmh:.0f}</td><td class='num'>{row.max_kmh:.0f}</td>"
        f"<td class='num'>{'' if pd.isna(row.climb_m) else f'{row.climb_m:.0f}'}</td>"
        f"<td class='num'>{row.temperature_c:.1f}</td>"
        f"<td>{'slow, bridges a gap' if row.slow_bridge else ''}</td></tr>"
        for row in t.itertuples()
    )
    odometer_km = r.old_display_km + r.new_display_km
    gps_km = float(t["gps_km"].sum())
    bridge_km = float(t.loc[t["slow_bridge"], "km"].sum())
    s = r.scored
    return f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Fiido rides before the app, rebuilt from GPS</title>
<link rel="stylesheet" href="https://unpkg.com/leaflet@1.9.4/dist/leaflet.css">
<script src="https://unpkg.com/leaflet@1.9.4/dist/leaflet.js"></script>
<style>
:root {{ --fg:#1d1d1f; --muted:#6e6e73; --line:#e3e3e8; --bg:#fbfbfd; --accent:#0a84ff; }}
@media (prefers-color-scheme: dark) {{ :root {{ --fg:#f2f2f7; --muted:#a1a1a6; --line:#3a3a3c; --bg:#1c1c1e; --accent:#64d2ff; }} }}
body {{ font: 15px/1.5 -apple-system, BlinkMacSystemFont, sans-serif; color:var(--fg); background:var(--bg); max-width: 1000px; margin: 32px auto; padding: 0 20px; }}
h2 {{ margin-top: 34px; border-bottom: 1px solid var(--line); padding-bottom: 6px; font-size: 19px; }}
.sub {{ color: var(--muted); }}
.kpis {{ display:grid; grid-template-columns: repeat(4, 1fr); gap: 12px; }}
.kpi {{ border:1px solid var(--line); border-radius:10px; padding:12px; }}
.kpi b {{ display:block; font-size: 24px; font-variant-numeric: tabular-nums; }}
.kpi span {{ color: var(--muted); font-size: 13px; }}
table {{ border-collapse: collapse; width: 100%; font-size: 13.5px; }}
th, td {{ text-align:left; padding: 5px 8px; border-bottom: 1px solid var(--line); }}
th {{ color: var(--muted); }} td.num, th.num {{ text-align:right; font-variant-numeric: tabular-nums; }}
.months {{ display:grid; grid-template-columns: 70px 1fr 150px; gap: 4px 10px; align-items:center; font-size: 13.5px; }}
.bar {{ background: var(--accent); height: 14px; border-radius: 2px; }}
#map {{ height: 560px; border-radius: 10px; border: 1px solid var(--line); }}
.legend span {{ display:inline-block; width: 18px; height: 4px; margin: 0 6px 3px 14px; vertical-align: middle; }}
.scroll {{ max-height: 420px; overflow-y: auto; }}
a {{ color: var(--accent); }}
</style></head><body>
<h1>Fiido rides before the app, rebuilt from GPS</h1>
<p class="sub">{r.settings.purchase_date:%-d %b %Y} to the first app ride, from Trace GPS. Ride distances below are scaled so each display's rides add up to what it moved; the comparison shows the GPS distances before scaling.</p>

<div class="kpis">
  <div class="kpi"><b>{len(t)}</b><span>rides found</span></div>
  <div class="kpi"><b>{gps_km:,.0f} km</b><span>GPS total</span></div>
  <div class="kpi"><b>{odometer_km:,.0f} km</b><span>odometer says</span></div>
  <div class="kpi"><b>{pct(gps_km, odometer_km)}</b><span>GPS vs odometer</span></div>
</div>

<h2>Against the odometer</h2>
<table>
<tr><th>Period</th><th class="num">GPS</th><th class="num">Odometer</th><th class="num">Difference</th></tr>
<tr><td>Before the display swap ({r.settings.display_swap_date:%-d %b})</td><td class="num">{r.gps_before_swap:.0f} km</td><td class="num">{r.old_display_km:.1f} km</td><td class="num">{pct(r.gps_before_swap, r.old_display_km)}</td></tr>
<tr><td>After it</td><td class="num">{r.gps_after_swap:.0f} km</td><td class="num">{r.new_display_km:.1f} km</td><td class="num">{pct(r.gps_after_swap, r.new_display_km)}</td></tr>
</table>
<p class="sub">The swap date is approximate.</p>

<h2>Per month</h2>
<div class="months">{month_rows}</div>

<h2>How well it works on rides the app recorded</h2>
<p>The same method, run blind on {local(s.first):%-d %b} to {local(s.last):%-d %b %Y}, as if the app hadn't been there:</p>
<table>
<tr><td>App rides found</td><td class="num">{s.app_rides_found} of {s.app_ride_count}</td></tr>
<tr><td>Rides found that the app didn't record</td><td class="num">{s.extra}</td></tr>
<tr><td>Breaks in the "bike is where you left it" chain</td><td class="num">{s.breaks}</td></tr>
<tr><td>Distance: GPS vs app</td><td class="num">{s.gps_km:.1f} km vs {s.app_km:.1f} km</td></tr>
</table>

<h2>Map</h2>
<p class="legend"><span style="background:#30d158"></span>ride<span style="background:#ff9f0a"></span>slow ride that bridges a gap ({r.bridge_count}, {bridge_km:.0f} km)<span style="background:#8e8e93"></span>rejected trip (toggle in the map)</p>
<div id="map"></div>

<h2>Rejected trips of {rides.MIN_KM} km or more</h2>
<table>{reasons}</table>

<h2>Breaks left in the chain ({len(r.breaks)})</h2>
<p class="sub">A ride that doesn't start within {rides.SAME_PLACE_M} m of where the last one ended: a missed ride, a trip that wasn't the bike, or the bike moved another way. Click one to see it on the map.</p>
<div class="scroll"><table><tr><th>When</th><th class="num">Gap</th></tr>{breaks}</table></div>

<h2>All rides</h2>
<div class="scroll"><table>
<tr><th>Start</th><th class="num">Min</th><th class="num">Km</th><th class="num">Odometer at start</th><th class="num">Moving km/h</th><th class="num">Max km/h</th><th class="num">Climb m</th><th class="num">°C</th><th></th></tr>
{ride_rows}
</table></div>

<script>
const trips = {json.dumps(r.map_trips)};
const map = L.map('map').setView([52.52, 13.405], 12);
L.tileLayer('https://{{s}}.tile.openstreetmap.org/{{z}}/{{x}}/{{y}}.png', {{maxZoom: 19, attribution: '&copy; OpenStreetMap'}}).addTo(map);
const colours = {{ride: '#30d158', bridge: '#ff9f0a', rejected: '#8e8e93'}};
const layers = {{ride: L.layerGroup(), bridge: L.layerGroup(), rejected: L.layerGroup()}};
for (const t of trips) {{
  L.polyline(t.path, {{color: colours[t.kind], weight: t.kind === 'rejected' ? 2 : 3, opacity: t.kind === 'rejected' ? 0.5 : 0.7}})
    .bindTooltip(t.label).addTo(layers[t.kind]);
}}
layers.ride.addTo(map); layers.bridge.addTo(map);
L.control.layers(null, {{'Rides': layers.ride, 'Slow bridges': layers.bridge, 'Rejected': layers.rejected}}).addTo(map);
let gap = null;
document.querySelectorAll('a[data-from]').forEach(a => a.addEventListener('click', e => {{
  e.preventDefault();
  const from = JSON.parse(a.dataset.from), to = JSON.parse(a.dataset.to);
  if (gap) map.removeLayer(gap);
  gap = L.polyline([from, to], {{color: '#ff375f', weight: 4, dashArray: '6 6'}}).addTo(map);
  map.fitBounds(gap.getBounds().pad(1.5));
  document.getElementById('map').scrollIntoView({{behavior: 'smooth'}});
}}));
</script>
</body></html>
"""


if __name__ == "__main__":
    main()
