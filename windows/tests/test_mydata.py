import unittest
from datetime import datetime, timezone
from unittest import mock

from fastweather.models import mydata
from fastweather.models.settings import AppSettings
from fastweather.models.weather import local_now
from fastweather.services import mydata_service
from fastweather.ui.formatters import Formatter


class MyDataCatalogTests(unittest.TestCase):
    def test_keys_unique(self):
        keys = [p.key for p in mydata.CATALOG]
        self.assertEqual(len(keys), len(set(keys)))

    def test_categories_ordered_unique(self):
        cats = mydata.categories()
        self.assertEqual(len(cats), len(set(cats)))
        self.assertIn("Air Quality", cats)
        self.assertIn("Marine & Ocean", cats)

    def test_endpoints_valid(self):
        for p in mydata.CATALOG:
            self.assertIn(p.endpoint, ("forecast", "marine", "air_quality"))


class FormatValueTests(unittest.TestCase):
    def setUp(self):
        self.fmt = Formatter(AppSettings())

    def test_none(self):
        p = mydata.CATALOG_BY_KEY["temperature_2m"]
        self.assertEqual(mydata.format_value(p, None, self.fmt), "N/A")

    def test_temperature(self):
        p = mydata.CATALOG_BY_KEY["temperature_2m"]
        self.assertEqual(mydata.format_value(p, 20.0, self.fmt), "68.0°F")

    def test_raw_with_unit(self):
        p = mydata.CATALOG_BY_KEY["pm2_5"]
        self.assertEqual(mydata.format_value(p, 12.5, self.fmt), "12.5 µg/m³")

    def test_raw_trims_trailing_zeros(self):
        p = mydata.CATALOG_BY_KEY["cape"]
        self.assertEqual(mydata.format_value(p, 0.0, self.fmt), "0 J/kg")


class ExtractTests(unittest.TestCase):
    def test_picks_current_hour(self):
        results, errors = {}, {}
        data = {
            "hourly": {
                "time": ["2026-07-22T00:00", "2026-07-22T01:00"],
                "cape": [11.0, 22.0],
            }
        }
        mydata_service._extract(data, ["cape"], "2026-07-22T01:00", results, errors, "forecast")
        self.assertEqual(results["cape"], 22.0)

    def _day(self, key, day="2026-12-27"):
        """One day, hourly, where each value is its hour."""
        return {"hourly": {"time": [f"{day}T{h:02}:00" for h in range(24)],
                           key: [float(h) for h in range(24)]}}

    def test_between_hours_uses_this_hour_not_midnight(self):
        # Readings come every 15 minutes. Anything but :00 used to miss, and
        # every value shown was midnight's.
        results = {}
        mydata_service._extract(self._day("cape"), ["cape"], "2026-12-27T18:45",
                                results, {}, "forecast")
        self.assertEqual(results["cape"], 18.0)

    def test_an_hour_that_is_not_in_the_data_is_not_guessed(self):
        results = {}
        mydata_service._extract(self._day("cape"), ["cape"], "2026-12-28T00:15",
                                results, {}, "forecast")
        self.assertIsNone(results["cape"])

    def test_marine_alone_uses_the_hour_at_the_place(self):
        # With no forecast value chosen there's no reading to take the time
        # from, so it comes from the clock and the place's own UTC offset.
        data = self._day("wave_height", "2026-12-28")
        data["utc_offset_seconds"] = 13 * 3600  # Auckland, a day ahead of the PC
        param = next(p for p in mydata.CATALOG if p.endpoint == "marine")
        data["hourly"][param.key] = data["hourly"]["wave_height"]
        now = datetime(2026, 12, 28, 0, 45, tzinfo=timezone.utc)
        with mock.patch.object(mydata_service.marine_service, "fetch_marine",
                               return_value=data), \
             mock.patch.object(mydata_service, "local_now",
                               lambda d: local_now(d, now)):
            values, errors = mydata_service.fetch_mydata(-36.8, 174.8, [param])
        self.assertEqual(errors, {})
        self.assertEqual(values[param.key], 13.0)


if __name__ == "__main__":
    unittest.main()
