"""Run the detector over the weeks the app recorded and compare with the app's rides."""

from collections import Counter
from dataclasses import dataclass

import pandas as pd

import rides
from config import TRACE_POINTS, app_rides


@dataclass(frozen=True)
class Score:
    first: float
    last: float
    found: list[rides.Trip]
    breaks: int
    app_rides_found: int
    app_ride_count: int
    extra: int
    gps_km: float
    app_km: float


def overlap(a0, a1, b0, b1) -> float:
    return max(0.0, min(a1, b1) - max(a0, b0))


def matches(a0, a1, b0, b1) -> bool:
    """The two overlap for at least half of the shorter one."""
    return overlap(a0, a1, b0, b1) >= 0.5 * min(a1 - a0, b1 - b0)


def score(points: pd.DataFrame, truth: pd.DataFrame) -> Score:
    """The detector run blind over the points from the first app ride on, against the app's rides."""
    window = points[points["t"] >= truth["start"].iloc[0]]
    found, _, breaks = rides.find(window)
    app = list(truth.itertuples())
    return Score(
        first=float(window["t"].iloc[0]),
        last=float(window["t"].iloc[-1]),
        found=found,
        breaks=len(breaks),
        app_rides_found=sum(any(matches(r.start, r.end, t.start, t.end) for t in found) for r in app),
        app_ride_count=len(app),
        extra=sum(not any(matches(r.start, r.end, t.start, t.end) for r in app) for t in found),
        gps_km=sum(t.km for t in found),
        app_km=float(truth["distance_km"].sum()),
    )


def main() -> None:
    points = rides.load(TRACE_POINTS)
    truth = app_rides()
    result = score(points, truth)
    trips = rides.trips(points[points["t"] >= truth["start"].iloc[0]])
    print(f"{len(trips)} trips: {dict(Counter(trip.rejection() or 'candidate' for trip in trips))}")
    print(f"{len(result.found)} rides, {result.breaks} chain breaks")
    for ride in truth.itertuples():
        if not any(matches(ride.start, ride.end, t.start, t.end) for t in result.found):
            near = [t for t in trips if overlap(ride.start, ride.end, t.start, t.end) > 0]
            why = "; ".join(f"{t.rejection() or 'kept'} {t.km:.1f} km max {t.max_kmh:.0f}" for t in near)
            print(f"MISSED {pd.Timestamp(ride.start, unit='s'):%Y-%m-%d %H:%M} {ride.distance_km:.1f} km: {why}")
    print(
        f"found {result.app_rides_found}/{result.app_ride_count}, extra {result.extra}; "
        f"GPS {result.gps_km:.1f} km vs app {result.app_km:.1f} km"
    )


if __name__ == "__main__":
    main()
