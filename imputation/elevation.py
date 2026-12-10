"""Climb from GPS altitudes, the same way the app works it out (`Elevation` in FiidoKit)."""

import numpy as np

SMOOTHING_WINDOW = 15
DEADBAND_M = 3.0


def climb_m(altitudes: list[float]) -> float:
    """`altitudes` in time order, about one per second."""
    if not altitudes:
        return 0.0
    values = np.asarray(altitudes, dtype=float)
    half = SMOOTHING_WINDOW // 2
    smoothed = [values[max(0, i - half) : min(len(values), i + half + 1)].mean() for i in range(len(values))]
    climb = 0.0
    turn = extreme = smoothed[0]
    rising = None
    for altitude in smoothed[1:]:
        if rising is None:
            if abs(altitude - turn) >= DEADBAND_M:
                rising, extreme = altitude > turn, altitude
        elif rising:
            if altitude > extreme:
                extreme = altitude
            elif extreme - altitude >= DEADBAND_M:
                climb += max(0.0, extreme - turn)
                turn, extreme, rising = extreme, altitude, False
        elif altitude < extreme:
            extreme = altitude
        elif altitude - extreme >= DEADBAND_M:
            climb += max(0.0, extreme - turn)
            turn, extreme, rising = extreme, altitude, True
    return climb + max(0.0, extreme - turn)
