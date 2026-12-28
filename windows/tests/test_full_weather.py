import unittest
from datetime import date, datetime, timedelta

from fastweather.models.settings import AppSettings, default_config
from fastweather.ui.formatters import Formatter
from fastweather.ui.full_weather_view import (
    build_day_lines, build_full_weather_lines, build_today_outlook,
)

# Canned payload: day 2 has a None max temp and hour 2 a None temp (real API quirk).
DATA = {
    "current": {
        "time": "2026-07-22T01:00", "temperature_2m": 20.0,
        "apparent_temperature": 18.0, "relative_humidity_2m": 60,
        "wind_speed_10m": 10.0, "wind_direction_10m": 90, "cloud_cover": 5,
    },
    "hourly": {
        "time": ["2026-07-22T01:00", "2026-07-22T02:00"],
        "temperature_2m": [20.0, None],
        "precipitation": [0, 0],
        "relative_humidity_2m": [60, 61],
    },
    "daily": {
        "time": ["2026-07-22", "2026-07-23"],
        "temperature_2m_max": [25.0, None],
        "temperature_2m_min": [15.0, 14.0],
        "sunrise": ["2026-07-22T05:30", "2026-07-23T05:31"],
        "sunset": ["2026-07-22T20:30", "2026-07-23T20:29"],
        "precipitation_sum": [0, 0],
    },
}


class FullWeatherTests(unittest.TestCase):
    def _build(self, cfg=None):
        s = AppSettings(cfg or default_config())
        return build_full_weather_lines("Testville", DATA, s, Formatter(s))

    def test_current_section(self):
        lines = self._build()
        self.assertIn("Report for Testville", lines)
        self.assertIn("CURRENT", lines)
        self.assertIn("Temp: 68.0°F", lines)          # 20C -> 68F
        self.assertIn("Feels Like: 64.4°F", lines)     # 18C -> 64.4F
        self.assertIn("Humidity: 60%", lines)

    def test_none_values_are_skipped_not_crashing(self):
        # day 2 max is None: its line must have Low but not High, no exception.
        lines = self._build()
        day2 = [ln for ln in lines if ln.startswith("Thu Jul 23")]
        self.assertEqual(len(day2), 1)
        self.assertIn("Low 57°F", day2[0])   # 14C -> 57F
        self.assertNotIn("High", day2[0])

    def test_hourly_none_temp_skipped(self):
        lines = self._build()
        # second hour (02:00 AM) had None temp -> no temp token, still a line
        hour2 = [ln for ln in lines if ln.startswith("02:00 AM")]
        self.assertEqual(len(hour2), 1)
        self.assertNotIn("°F", hour2[0].replace("02:00 AM:", ""))

    def test_footer(self):
        self.assertEqual(self._build()[-1], "Data by Open-Meteo.com (CC BY 4.0)")


def _full_payload(now="2026-12-27T18:45", past=7, ahead=16):
    """A payload shaped like the Full Weather fetch: past days, then today on.

    A day's high in Celsius is its position, so a line says which day it read.
    Past days are windy with strong sun; today and later are neither.
    """
    today = date.fromisoformat(now[:10])
    days = [(today + timedelta(days=n)).isoformat() for n in range(-past, ahead)]
    n = len(days)
    first = datetime.fromisoformat(days[0])
    hours = [(first + timedelta(hours=h)).strftime("%Y-%m-%dT%H:%M") for h in range(24 * n)]
    return {
        "current": {"time": now, "temperature_2m": 1.0},
        "hourly": {
            "time": hours,
            "temperature_2m": [float(h // 24) for h in range(24 * n)],
            "uv_index": [float(h % 24) for h in range(24 * n)],
        },
        "daily": {
            "time": days,
            "temperature_2m_max": [float(i) for i in range(n)],
            "temperature_2m_min": [float(i) for i in range(n)],
            "uv_index_max": [9.0] * past + [2.0] * ahead,
            "windspeed_10m_max": [80.0] * past + [10.0] * ahead,
        },
    }


class PastDaysInTheDataTests(unittest.TestCase):
    """The fetch asks for seven past days so Prev Day can show them. The report
    used to list them as the forecast, and read today's outlook from the first."""

    def setUp(self):
        self.s = AppSettings(default_config())
        self.s["units"]["temperature"] = "C"
        self.fmt = Formatter(self.s)

    def _section(self, data, name):
        lines = build_full_weather_lines("Testville", data, self.s, self.fmt)
        body = lines[lines.index(name) + 1:]
        return body[:body.index("")]

    def test_daily_starts_today_and_keeps_every_day_ahead(self):
        daily = self._section(_full_payload(), "DAILY")
        self.assertEqual(len(daily), 16)
        self.assertTrue(daily[0].startswith("Sun Dec 27: High 7°C"), daily[0])
        self.assertTrue(daily[-1].startswith("Mon Jan 11: High 22°C"), daily[-1])

    def test_daily_uses_the_citys_date_not_the_pcs(self):
        # The same moment in Honolulu, Chicago and Auckland. Only the reading's
        # own local time says which day it is there.
        for now, first in (("2026-12-27T14:45", "Sun Dec 27"),
                           ("2026-12-27T18:45", "Sun Dec 27"),
                           ("2026-12-28T13:45", "Mon Dec 28")):
            with self.subTest(now=now):
                daily = self._section(_full_payload(now), "DAILY")
                self.assertTrue(daily[0].startswith(first), daily[0])

    def test_daily_just_after_and_just_before_midnight(self):
        self.assertTrue(self._section(_full_payload("2026-12-28T00:00"), "DAILY")[0]
                        .startswith("Mon Dec 28"))
        self.assertTrue(self._section(_full_payload("2026-12-27T23:45"), "DAILY")[0]
                        .startswith("Sun Dec 27"))

    def test_data_that_starts_today_is_unchanged(self):
        daily = self._section(_full_payload(past=0), "DAILY")
        self.assertEqual(len(daily), 16)
        self.assertTrue(daily[0].startswith("Sun Dec 27"))

    def test_hourly_starts_now(self):
        hourly = self._section(_full_payload("2026-12-27T18:15"), "HOURLY")
        self.assertEqual(len(hourly), 24)
        self.assertTrue(hourly[0].startswith("06:00 PM: 7°C"), hourly[0])

    def test_outlook_ignores_last_weeks_sun_and_wind(self):
        self.assertEqual(build_today_outlook(_full_payload(), self.s, self.fmt), [])

    def test_outlook_warns_from_todays_values(self):
        data = _full_payload()
        data["daily"]["uv_index_max"] = [2.0] * 7 + [8.0] + [2.0] * 15
        data["daily"]["windspeed_10m_max"] = [10.0] * 7 + [60.0] + [10.0] * 15
        outlook = build_today_outlook(data, self.s, self.fmt)
        self.assertEqual(outlook[0], "High UV today (max 8)")
        self.assertTrue(outlook[1].startswith("Breezy today (up to 37"), outlook)

    def test_outlook_survives_missing_values(self):
        data = _full_payload()
        data["daily"]["uv_index_max"] = [9.0]
        data["daily"]["windspeed_10m_max"] = None
        self.assertEqual(build_today_outlook(data, self.s, self.fmt), [])

    def test_prev_day_still_shows_each_past_day(self):
        data = _full_payload()
        for back in range(1, 8):
            day = (date(2026, 12, 27) - timedelta(days=back)).isoformat()
            with self.subTest(day=day):
                lines = build_day_lines("Testville", data, self.s, self.fmt, day, f"-{back}")
                self.assertIn(f"High {7 - back}°C", lines[lines.index("SUMMARY") + 1])
                hourly = lines[lines.index("HOURLY") + 1:]
                self.assertEqual(len(hourly[:hourly.index("")]), 24)

    def test_uv_index_line_is_this_hours_between_hours(self):
        # The current reading has no UV, so the line takes it from the hourly
        # data. It said 0 unless the reading was exactly on the hour.
        self.s["current"]["uv_index"] = True
        data = _full_payload("2026-12-27T12:45")
        lines = build_full_weather_lines("Testville", data, self.s, self.fmt)
        self.assertIn("UV Index: 12.0", lines)
        data["hourly"]["uv_index"] = [None] * len(data["hourly"]["time"])
        lines = build_full_weather_lines("Testville", data, self.s, self.fmt)
        self.assertIn("UV Index: 0", lines)


if __name__ == "__main__":
    unittest.main()
