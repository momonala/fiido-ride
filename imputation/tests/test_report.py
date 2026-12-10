from datetime import date

import numpy as np

from config import Settings
from report import odometers

SETTINGS = Settings(
    purchase_date=date(2025, 3, 1),
    display_swap_date=date(2025, 4, 1),
    purchase_odometer_km=100.0,
    old_display_km=150.0,
)


def test_each_display_s_rides_are_fitted_to_what_that_display_moved():
    gps_km = np.array([10.0, 15.0, 20.0, 20.0])
    before_swap = np.array([True, True, False, False])

    start, end = odometers(gps_km, before_swap, SETTINGS, new_display_at_app_km=30.0)

    assert np.allclose(start, [100.0, 120.0, 150.0, 165.0])
    assert np.allclose(end, [120.0, 150.0, 165.0, 180.0])
