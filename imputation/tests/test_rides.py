import numpy as np
import pandas as pd

import rides
from elevation import climb_m

START = 1_780_000_000
BERLIN = (52.52, 13.40)


def track(kmh: float, seconds: int, start: float = START, origin=BERLIN, motion: str = "automotive") -> pd.DataFrame:
    """A straight track due north at a steady speed, one point a second."""
    t = start + np.arange(seconds, dtype=float)
    metres = np.arange(seconds) * kmh / 3.6
    return pd.DataFrame(
        {
            "t": t,
            "lat": origin[0] + metres / 111_320,
            "lon": np.full(seconds, origin[1]),
            "speed": np.full(seconds, kmh / 3.6),
            "altitude": np.full(seconds, 40.0),
            "horizontal_accuracy": np.full(seconds, 5.0),
            "motion": motion,
        }
    )


def test_a_steady_ride_in_berlin_counts_and_a_fast_trip_does_not():
    ride = track(22, 600)
    car = track(50, 600, start=START + 3600)

    found = rides.trips(pd.concat([ride, car], ignore_index=True))

    assert [trip.rejection() for trip in found] == [None, "faster than 38 km/h"]
    assert round(found[0].km, 1) == 3.7


def test_a_stop_of_two_minutes_splits_a_ride_and_a_shorter_one_does_not():
    first = track(22, 300)
    after_short_stop = track(22, 300, start=START + 300 + 90, origin=(first["lat"].iloc[-1], BERLIN[1]))
    after_long_stop = track(22, 300, start=START + 690 + 150, origin=(after_short_stop["lat"].iloc[-1], BERLIN[1]))

    found = rides.trips(pd.concat([first, after_short_stop, after_long_stop], ignore_index=True))

    assert len(found) == 2


def test_walking_points_do_not_count_as_riding():
    walk = track(20, 600, motion="walking")

    assert rides.trips(walk) == []


def test_a_ride_that_starts_away_from_the_bike_is_a_break_in_the_chain():
    home_to_work = track(22, 600)
    work_end = (home_to_work["lat"].iloc[-1], BERLIN[1])
    work_to_home = track(22, 600, start=START + 3600, origin=work_end)
    elsewhere = track(22, 600, start=START + 7200, origin=(52.45, 13.30))

    found, _, breaks = rides.find(pd.concat([home_to_work, work_to_home, elsewhere], ignore_index=True))

    assert len(found) == 3
    assert len(breaks) == 1


def test_climb_ignores_jitter_and_counts_a_hill():
    assert climb_m([40 + (2.0 if i % 2 else -2.0) for i in range(300)]) == 0
    assert abs(climb_m([30 + i * 0.1 for i in range(200)] + [50 - i * 0.1 for i in range(200)]) - 20) < 2


def test_a_slow_trip_that_fills_a_gap_exactly_counts():
    out = track(22, 600)
    there = (out["lat"].iloc[-1], BERLIN[1])
    slow_back = track(11, 1200, start=START + 3600, origin=there)
    slow_back["lat"] = there[0] - (slow_back["lat"] - there[0])
    slow_back.loc[100:110, "speed"] = 18 / 3.6
    home_again = track(22, 600, start=START + 7200)

    found, bridges, breaks = rides.find(pd.concat([out, slow_back, home_again], ignore_index=True))

    assert len(found) == 3
    assert len(bridges) == 1
    assert breaks == []
