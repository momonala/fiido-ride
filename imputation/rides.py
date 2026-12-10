"""Find Fiido rides in Trace GPS points: cut the points into trips, keep the ones that look like the bike, then keep
only those that start where the bike was left."""

import itertools
from dataclasses import dataclass
from enum import StrEnum

import numpy as np
import pandas as pd

from elevation import climb_m

MAX_ACCURACY_M = 50
CLIMB_ACCURACY_M = 20
MOVING_MS = 3 / 3.6
STOP_SECONDS = 120
NOT_RIDING_MOTIONS = {"walking", "running"}

BERLIN_LAT = (52.338, 52.676)
BERLIN_LON = (13.088, 13.761)
MAX_KMH = 38
SMOOTHING_POINTS = 5
MIN_MOVING_KMH = 12
MIN_KM = 0.5
STEADY_KMH = (15, 26)
MIN_STEADY_SHARE = 0.3
MAX_WALKING_SHARE = 0.5

SLOW_RIDE_MIN_MOVING_KMH = 8
SLOW_RIDE_MIN_MAX_KMH = 15

SAME_PLACE_M = 400
CHAIN_BREAK_PENALTY_KM = 3


def load(path) -> pd.DataFrame:
    points = pd.read_csv(path)
    points["t"] = epoch_seconds(points["timestamp"])
    points.loc[points["speed"] < 0, "speed"] = np.nan
    points = points[points["horizontal_accuracy"] <= MAX_ACCURACY_M]
    return (
        points.drop_duplicates("t")
        .sort_values("t")
        .reset_index(drop=True)[["t", "lat", "lon", "speed", "altitude", "horizontal_accuracy", "motion"]]
    )


def epoch_seconds(times: pd.Series) -> pd.Series:
    return (pd.to_datetime(times, utc=True) - pd.Timestamp(0, tz="UTC")).dt.total_seconds()


def metres(lat1, lon1, lat2, lon2):
    lat1, lon1, lat2, lon2 = map(np.radians, (lat1, lon1, lat2, lon2))
    a = np.sin((lat2 - lat1) / 2) ** 2 + np.cos(lat1) * np.cos(lat2) * np.sin((lon2 - lon1) / 2) ** 2
    return 6_371_000 * 2 * np.arcsin(np.sqrt(a))


def with_speed(points: pd.DataFrame) -> pd.DataFrame:
    """Fills speeds the phone didn't report from the distance to the previous point."""
    step_m = metres(points["lat"].shift(), points["lon"].shift(), points["lat"], points["lon"])
    step_s = points["t"].diff()
    derived = (step_m / step_s).where(step_s.between(0, 10))
    return points.assign(speed=points["speed"].fillna(derived))


class Rejection(StrEnum):
    SHORT = f"shorter than {MIN_KM} km"
    WALKING = "mostly walking"
    OUTSIDE_BERLIN = "leaves Berlin"
    FAST = f"faster than {MAX_KMH} km/h"
    SLOW = f"moving speed under {MIN_MOVING_KMH} km/h"
    UNSTEADY = "too little steady riding"


@dataclass
class Trip:
    start: float
    end: float
    points: pd.DataFrame
    walking_share: float

    @property
    def moving(self) -> pd.DataFrame:
        return self.points[self.points["speed"] >= MOVING_MS]

    @property
    def km(self) -> float:
        moving = self.moving
        return float(metres(moving["lat"].shift(), moving["lon"].shift(), moving["lat"], moving["lon"]).sum() / 1000)

    @property
    def max_kmh(self) -> float:
        smoothed = self.moving["speed"].rolling(SMOOTHING_POINTS, center=True, min_periods=SMOOTHING_POINTS).median()
        return float(smoothed.max() * 3.6) if smoothed.notna().any() else 0.0

    @property
    def moving_kmh(self) -> float:
        return float(self.moving["speed"].median() * 3.6)

    @property
    def steady_share(self) -> float:
        kmh = self.moving["speed"] * 3.6
        return float(kmh.between(*STEADY_KMH).mean())

    @property
    def climb_m(self) -> float | None:
        accurate = self.points[self.points["horizontal_accuracy"] <= CLIMB_ACCURACY_M]
        return climb_m(accurate["altitude"].tolist()) if len(accurate) > 1 else None

    @property
    def in_berlin(self) -> bool:
        return bool(self.points["lat"].between(*BERLIN_LAT).all() and self.points["lon"].between(*BERLIN_LON).all())

    @property
    def first(self) -> tuple[float, float]:
        row = self.moving.iloc[0]
        return row["lat"], row["lon"]

    @property
    def last(self) -> tuple[float, float]:
        row = self.moving.iloc[-1]
        return row["lat"], row["lon"]

    def rejection(self) -> Rejection | None:
        """Why this trip isn't the bike, or None if it could be."""
        if self.km < MIN_KM:
            return Rejection.SHORT
        if self.walking_share > MAX_WALKING_SHARE:
            return Rejection.WALKING
        if not self.in_berlin:
            return Rejection.OUTSIDE_BERLIN
        if self.max_kmh > MAX_KMH:
            return Rejection.FAST
        if self.moving_kmh < MIN_MOVING_KMH:
            return Rejection.SLOW
        if self.steady_share < MIN_STEADY_SHARE:
            return Rejection.UNSTEADY
        return None

    @property
    def could_be_slow_ride(self) -> bool:
        """Too slow or unsteady to count by itself, but nothing else rules it out."""
        return (
            self.rejection() in {Rejection.SLOW, Rejection.UNSTEADY}
            and self.moving_kmh >= SLOW_RIDE_MIN_MOVING_KMH
            and self.max_kmh >= SLOW_RIDE_MIN_MAX_KMH
        )


def trips(points: pd.DataFrame) -> list[Trip]:
    """Moving stretches with no stop of `STOP_SECONDS` or longer; walking and running points count as a stop."""
    points = with_speed(points)
    walking = points["motion"].isin(NOT_RIDING_MOTIONS)
    riding = points[~walking]
    moving_times = riding.loc[riding["speed"] >= MOVING_MS, "t"].to_numpy()
    if len(moving_times) == 0:
        return []
    breaks = np.flatnonzero(np.diff(moving_times) >= STOP_SECONDS)
    starts = np.r_[moving_times[0], moving_times[breaks + 1]]
    ends = np.r_[moving_times[breaks], moving_times[-1]]

    all_t = points["t"].to_numpy()
    riding_t = riding["t"].to_numpy()
    moving_all = (points["speed"] >= MOVING_MS).to_numpy()
    walking_all = walking.to_numpy()
    found = []
    for start, end in zip(starts, ends, strict=True):
        lo, hi = np.searchsorted(riding_t, start), np.searchsorted(riding_t, end, side="right")
        a, b = np.searchsorted(all_t, start), np.searchsorted(all_t, end, side="right")
        moving_in = moving_all[a:b]
        walking_share = float(walking_all[a:b][moving_in].mean()) if moving_in.any() else 0.0
        found.append(Trip(start, end, riding.iloc[lo:hi], walking_share))
    return found


def chain(candidates: list[Trip]) -> tuple[list[Trip], list[tuple[Trip, Trip]]]:
    """The set of candidates with the most km where each ride starts where the previous one ended, paying
    `CHAIN_BREAK_PENALTY_KM` for each ride that doesn't. Returns the rides and the breaks (previous ride, next ride)."""
    n = len(candidates)
    if n == 0:
        return [], []
    km = np.array([trip.km for trip in candidates])
    firsts = np.array([trip.first for trip in candidates])
    lasts = np.array([trip.last for trip in candidates])
    best = km.copy()
    previous = np.full(n, -1)
    for i in range(1, n):
        joins = metres(lasts[:i, 0], lasts[:i, 1], firsts[i, 0], firsts[i, 1]) <= SAME_PLACE_M
        scores = best[:i] + km[i] - np.where(joins, 0, CHAIN_BREAK_PENALTY_KM)
        j = int(np.argmax(scores))
        if scores[j] > best[i]:
            best[i], previous[i] = scores[j], j
    i = int(np.argmax(best))
    picked = []
    while i >= 0:
        picked.append(i)
        i = previous[i]
    picked.reverse()
    rides = [candidates[i] for i in picked]
    breaks = [(a, b) for a, b in itertools.pairwise(rides) if metres(*a.last, *b.first) > SAME_PLACE_M]
    return rides, breaks


def bridge(rides: list[Trip], others: list[Trip]) -> tuple[list[Trip], list[Trip]]:
    """Fills each break with a trip from `others` that starts where the bike was and ends where the next ride starts.
    Returns the rides with the bridges added, and the bridges."""
    bridges = []
    for a, b in itertools.pairwise(rides):
        if metres(*a.last, *b.first) <= SAME_PLACE_M:
            continue
        fits = [
            trip
            for trip in others
            if a.end < trip.start
            and trip.end < b.start
            and metres(*a.last, *trip.first) <= SAME_PLACE_M
            and metres(*trip.last, *b.first) <= SAME_PLACE_M
        ]
        if fits:
            bridges.append(max(fits, key=lambda trip: trip.km))
    return sorted(rides + bridges, key=lambda trip: trip.start), bridges


def find(points: pd.DataFrame) -> tuple[list[Trip], list[Trip], list[tuple[Trip, Trip]]]:
    """The rides in `points`, which of them were bridges, and the breaks left in the chain."""
    found = trips(points)
    rides, _ = chain([trip for trip in found if trip.rejection() is None])
    picked = {id(trip) for trip in rides}
    others = [
        trip for trip in found if id(trip) not in picked and (trip.rejection() is None or trip.could_be_slow_ride)
    ]
    rides, bridges = bridge(rides, others)
    breaks = [(a, b) for a, b in itertools.pairwise(rides) if metres(*a.last, *b.first) > SAME_PLACE_M]
    return rides, bridges, breaks
