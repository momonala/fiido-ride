"""Where the data is, and the bike's facts that stay out of this public repo."""

import json
import sqlite3
from dataclasses import dataclass
from datetime import date
from pathlib import Path

import pandas as pd

from rides import epoch_seconds

REPO = Path(__file__).parent.parent
DATA = REPO / "data"
TRACE_POINTS = DATA / "imputation" / "trace.csv.gz"
SETTINGS = DATA / "imputation" / "settings.json"
BIKE_CONFIG = REPO / "ios-app" / "Local.xcconfig"
APP_BUNDLE_FILE = REPO / "ios-app" / "FiidoRideMo" / "RebuiltRides.json"


@dataclass(frozen=True)
class Settings:
    """Dates from `settings.json`; odometer readings from the app's `Local.xcconfig`, so both use the same ones."""

    purchase_date: date
    display_swap_date: date
    purchase_odometer_km: float
    old_display_km: float

    @classmethod
    def load(cls) -> "Settings":
        dates = json.loads(SETTINGS.read_text())
        bike = {
            key.strip(): value.strip()
            for key, _, value in (line.partition("=") for line in BIKE_CONFIG.read_text().splitlines())
            if value
        }
        return cls(
            purchase_date=date.fromisoformat(dates["purchase_date"]),
            display_swap_date=date.fromisoformat(dates["display_swap_date"]),
            purchase_odometer_km=float(bike["PURCHASE_ODOMETER_KM"]),
            old_display_km=float(bike["OLD_DISPLAY_KM"]),
        )


def app_rides() -> pd.DataFrame:
    """The app's recorded rides, oldest first, with start and end as epoch seconds."""
    with sqlite3.connect(DATA / "fiido.sqlite") as conn:
        found = pd.read_sql("SELECT start, end, start_odometer_km, distance_km FROM rides ORDER BY start", conn)
    found["start"] = epoch_seconds(found["start"])
    found["end"] = epoch_seconds(found["end"])
    return found
