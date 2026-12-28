"""The detailed forecast: what's asked for, what's made of the answers, and the rows
in Full Weather. Replies are the services' own from December 2026, cut down. No
network, no windows."""

import copy
import json
import math
import unittest
from datetime import datetime, timedelta, timezone
from unittest import mock

import requests

from fastweather.models.settings import default_config
from fastweather.services import errors
from fastweather.services import detailed_forecast_service as S
from fastweather.ui import detailed_forecast as U
from fastweather.ui.formatters import Formatter
from fastweather.ui.full_weather_view import build_full_weather_lines
from fastweather.ui.line_changes import plan

POINTS = {"properties": {"forecast": "https://api.weather.gov/gridpoints/MKX/89,61/forecast"}}
US = {"properties": {"units": "us", "updateTime": "2026-12-23T03:34:46+00:00", "periods": [
    {"name": "Tonight", "endTime": "2026-12-23T06:00:00-06:00",
     "detailedForecast": "Rain before 4am. Cloudy, with a low around 46."},
    {"name": "Saturday", "endTime": "2026-12-26T18:00:00-06:00",
     "detailedForecast": "Partly sunny, with a high near 39."},
    {"name": "Saturday Night", "endTime": "2026-12-27T06:00:00-06:00",
     "detailedForecast": "Partly cloudy, with a low around 26."},
    {"name": "Sunday", "endTime": "2026-12-27T18:00:00-06:00", "detailedForecast": "  "},
]}}
EASTERN = -5 * 3600
EASTERN_ZONE = timezone(timedelta(hours=-5))
EVENING = datetime(2026, 12, 24, 2, 15, tzinfo=timezone.utc)  # Wednesday 9:15 PM in Toronto
MILWAUKEE = (43.0349931, -87.922497)
TORONTO = (43.6534817, -79.3839347)


def utc(text):
    return datetime.fromisoformat(text)


def place(name, lat, lon, issued="2026-12-23T22:50:00Z", periods=None):
    periods = periods or [
        ("Tonight", "Wednesday night", "Rain. Wind southeast 20 km/h. Low 9.", "Low 9."),
        ("Thursday", "Thursday", "Periods of rain. Temperature falling to minus 1 in the afternoon.",
         "Temperature falling to minus 1 in the afternoon."),
    ]
    return {"geometry": {"type": "Point", "coordinates": [lon, lat]}, "properties": {
        "name": {"en": name}, "forecastGroup": {"timestamp": {"en": issued}, "forecasts": [
            {"period": {"textForecastName": {"en": p[0]}, "value": {"en": p[1]}},
             "textSummary": {"en": p[2]}, "temperatures": {"textSummary": {"en": p[3]}}}
            for p in periods]}}}


def reply(*places):
    return {"type": "FeatureCollection", "features": list(places)}


def nearest(data, at=TORONTO, reach=25, now=EVENING):
    return S.nearest_canadian(data, *at, reach, EASTERN, now)


class WhichServiceTests(unittest.TestCase):
    def test_by_name(self):
        for name, lon, source in (
                ("Madison, Wisconsin, United States", -89.4, "us"),
                ("Maui, Hawaii, United States of America", -156.3, "us"),
                ("Golden Gate Bridge, San Francisco", -122.5, "us"),
                ("Madison, Wisconsin", -89.4, "us"),  # from Add My Location
                ("San Juan, Puerto Rico", -66.1, "us"),
                ("Hagatna, Guam", 144.7, "us"),
                ("Toronto, Ontario, Canada", -79.4, "canada"),
                ("Hudson Bay - Canada", -85, "canada"),
                ("Lions Gate Bridge, Vancouver", -123.1, "canada"),
                ("Toronto, Ontario", -79.4, "canada"),
                ("Ontario, California", -117.6, "us"),
                ("Tbilisi, Georgia", 44.8, None),
                ("Pago Pago, American Samoa, United States", -170.7, None),
                ("Tijuana, Baja California, Mexico", -117, None),
                ("London, England, United Kingdom", -0.1, None)):
            self.assertEqual(S.source_for(name, lon), source, name)


class UsTextTests(unittest.TestCase):
    def test_keeps_the_services_words(self):
        f = S.parse_us(US)
        self.assertEqual(f.unit, "F")
        self.assertEqual([p.name for p in f.periods], ["Tonight", "Saturday", "Saturday Night"])
        self.assertEqual(f.periods[1].line("F"), "Saturday: Partly sunny, with a high near 39.")

    def test_unreadable_replies_are_failed_loads(self):
        kelvin = copy.deepcopy(US)
        kelvin["properties"]["units"] = "kelvin"
        for data in (None, [], {}, {"properties": None},
                     {"properties": {"units": "us", "periods": []}}, kelvin):
            with self.assertRaises(errors.PlainError) as caught:
                S.parse_us(data)
            self.assertNotIsInstance(caught.exception, S.NotCovered)

    def test_periods_that_are_over_are_left_out(self):
        f = S.parse_us(US)
        self.assertEqual(f.current_periods(utc("2026-12-23T11:59:59Z"))[0].name, "Tonight")
        self.assertEqual(f.current_periods(utc("2026-12-23T12:00:00Z"))[0].name, "Saturday")

    def test_source_line(self):
        f, central = S.parse_us(US), timezone(timedelta(hours=-6))
        self.assertEqual(f.source_line("F", "mi", utc("2026-12-23T04:00:00Z"), central),
                         "National Weather Service. Temperatures in Fahrenheit, updated 9:34 PM.")
        self.assertEqual(f.source_line("F", "mi", utc("2026-12-23T12:00:00Z"), central),
                         "National Weather Service. Temperatures in Fahrenheit, "
                         "updated Dec 22, 2026, 9:34 PM.")

    def test_point(self):
        self.assertEqual(S.us_point(*MILWAUKEE), "43.035,-87.9225")
        self.assertEqual(S.us_point(43.0, -100.0), "43,-100")
        # Pinned over water: the land beside it
        self.assertEqual(S.us_point(37.8197, -122.4786), "37.8077,-122.475")

    def test_lifetime(self):
        for value, seconds in (("public, max-age=1200, s-maxage=3600", 1200), ("max-age=86400", 3600),
                               ("s-maxage=3600", 300), (None, 300), ("no-cache", 300)):
            self.assertEqual(S.lifetime({"Cache-Control": value} if value else {}), seconds, value)


class RequestTests(unittest.TestCase):
    """``answers``: (part of the address, status, body, Cache-Control), first match wins."""

    def setUp(self):
        S.clear_cache()
        self.addCleanup(S.clear_cache)
        self.asked, self.answers = [], []
        patches = (mock.patch.object(S.http, "session", return_value=mock.Mock(get=self.get)),
                   mock.patch.object(S, "RETRY_DELAY", 0))
        for p in patches:
            p.start()
            self.addCleanup(p.stop)

    def get(self, url, params=None, timeout=None):
        full = requests.Request("GET", url, params=params).prepare().url
        self.asked.append(full)
        _, status, body, cache = next(a for a in self.answers if a[0] in full)
        resp = requests.Response()
        resp.status_code, resp.url = status, full
        resp._content = json.dumps(body).encode() if body is not None else b"<html>"
        if cache:
            resp.headers["Cache-Control"] = cache
        return resp

    def fetch(self, unit="F"):
        return S.fetch("us", *MILWAUKEE, unit)

    def test_asks_for_the_area_then_its_text_and_keeps_both(self):
        si = copy.deepcopy(US)
        si["properties"]["units"] = "si"
        self.answers = [("/points/", 200, POINTS, None), ("units=si", 200, si, "max-age=3600"),
                        ("/forecast", 200, US, "max-age=3600")]
        self.fetch()
        self.fetch()
        self.assertEqual(self.asked, ["https://api.weather.gov/points/43.035,-87.9225",
                                      "https://api.weather.gov/gridpoints/MKX/89,61/forecast?units=us"])
        self.assertEqual(self.fetch("C").unit, "C")
        self.assertEqual(len(self.asked), 3)

    def test_asks_again_once_out_of_date(self):
        self.answers = [("/points/", 200, POINTS, None), ("/forecast", 200, US, "max-age=0")]
        self.fetch()
        self.fetch()
        self.assertEqual(len(self.asked), 3)

    def test_no_forecast_is_not_covered(self):
        for answers in ([("/points/", 200, POINTS, None), ("/forecast", 404, {}, None)],
                        [("/points/", 200, {"properties": {"forecast": None}}, None)],
                        [("/points/", 404, {}, None)]):
            S.clear_cache()
            self.answers = answers
            with self.assertRaises(S.NotCovered):
                self.fetch()

    def test_server_error_is_tried_twice_and_named(self):
        self.answers = [("/points/", 502, {}, None)]
        with self.assertRaises(requests.HTTPError) as caught:
            self.fetch()
        self.assertEqual(len(self.asked), 2)
        self.assertIn("National Weather Service answered with an error (502)",
                      errors.plain(caught.exception))

    def test_a_reply_that_is_not_json_is_named(self):
        self.answers = [("/points/", 200, None, None)]
        with self.assertRaises(requests.JSONDecodeError) as caught:
            self.fetch()
        self.assertIn("National Weather Service", errors.plain(caught.exception))

    def test_redrawn_area_is_looked_up_again(self):
        self.answers = [("/points/", 200, POINTS, None), ("/forecast", 200, US, "max-age=0")]
        self.fetch()
        moved = {"properties": {"forecast": "https://api.weather.gov/gridpoints/MKX/90,62/forecast"}}
        self.answers = [("/points/", 200, moved, None), ("90,62", 200, US, None), ("89,61", 404, {}, None)]
        self.assertEqual(self.fetch().periods[0].name, "Tonight")

    def test_refuses_an_address_elsewhere(self):
        for address in ("https://example.com/forecast", "http://api.weather.gov/forecast"):
            S.clear_cache()
            self.asked.clear()
            self.answers = [("/points/", 200, {"properties": {"forecast": address}}, None)]
            with self.assertRaises(errors.PlainError):
                self.fetch()
            self.assertEqual(len(self.asked), 1)

    @staticmethod
    def current(name, lat, lon):
        now = datetime.now(timezone.utc)
        day = (now.astimezone(EASTERN_ZONE) + timedelta(days=1)).strftime("%A")
        return place(name, lat, lon, issued=(now - timedelta(hours=1)).isoformat(),
                     periods=[(day, day, "Sunny. High minus 3.", "High minus 3.")])

    def canada(self):
        return S.fetch("canada", *TORONTO, "F", EASTERN)

    def test_canada_is_one_request_then_kept(self):
        self.answers = [("api.weather.gc.ca", 200, reply(self.current("Toronto", 43.65, -79.38)), None)]
        self.assertEqual(self.canada(), self.canada())
        self.assertEqual(len(self.asked), 1)

    def test_canada_looks_further_when_nothing_is_close(self):
        barrie = reply(self.current("Barrie", 44.38, -79.7))
        self.answers = [("api.weather.gc.ca", 200, barrie, None)]
        self.assertEqual(self.canada().place, "Barrie")
        self.assertEqual(len(self.asked), 2)

    def test_canada_none_near_and_failures(self):
        self.answers = [("api.weather.gc.ca", 200, reply(), None)]
        with self.assertRaises(S.NotCovered):
            self.canada()
        self.answers = [("api.weather.gc.ca", 404, {}, None)]  # the service has moved
        with self.assertRaises(errors.PlainError) as caught:
            self.canada()
        self.assertNotIsInstance(caught.exception, S.NotCovered)
        self.answers = [("api.weather.gc.ca", 500, {}, None)]
        with self.assertRaises(requests.HTTPError):
            self.canada()


class CanadianPlaceTests(unittest.TestCase):
    def test_nearest_is_used_and_named(self):
        f = nearest(reply(place("Markham", 43.88, -79.26), place("Toronto", 43.65, -79.38)))
        self.assertEqual((f.place, f.unit), ("Toronto", "C"))
        self.assertTrue(f.suits("F") and f.suits("C"))

    def test_text_that_stopped_being_updated_is_passed_over(self):
        old = place("Greater Sudbury", 46.49, -81, issued="2026-12-09T18:00:00Z")
        at = (46.49, -81)
        self.assertEqual(nearest(reply(old, place("Sudbury", 46.49, -81)), at).place, "Sudbury")
        self.assertIsNone(nearest(reply(old), at))

    def test_out_of_reach_or_without_text(self):
        barrie = reply(place("Barrie", 44.38, -79.7))
        self.assertIsNone(nearest(barrie))
        self.assertIsNotNone(nearest(barrie, reach=100))
        self.assertIsNone(nearest(reply()))
        self.assertIsNone(nearest(reply({"geometry": {"coordinates": [-62.37, 82.5]}, "properties": {
            "name": {"en": "Alert"}, "forecastGroup": {}}}), (82.5, -62.35)))

    def test_changed_replies_are_failed_loads(self):
        two = json.dumps(reply(place("Toronto", 43.65, -79.38), place("Markham", 43.88, -79.26)))
        renamed = json.loads(two.replace("textSummary", "summary"))
        undated = reply(place("Toronto", 43.65, -79.38, issued="December 23"))
        for data in (None, {}, {"code": "InvalidParameterValue"}, renamed, undated):
            with self.assertRaises(errors.PlainError):
                nearest(data)

    def test_search_box_holds_everything_within_reach(self):
        for lat, lon in ((43.65, -79.38), (82.5, -62.35)):
            box = [float(v) for v in S.canada_params(lat, lon, 100)["bbox"].split(",")]
            tall = 100 / 111.2
            wide = tall / math.cos(math.radians(lat))
            self.assertTrue(box[0] <= lon - wide and box[1] <= lat - tall
                            and box[2] >= lon + wide and box[3] >= lat + tall)

    def names(self, now, issued="2026-12-23T22:50:00Z"):
        f = nearest(reply(place("Toronto", 43.65, -79.38, issued=issued)), now=utc(now))
        return f and [p.name for p in f.current_periods(utc(now))]

    def test_nights_end_at_six_and_days_at_six(self):
        self.assertEqual(self.names("2026-12-24T10:59:00Z"), ["Tonight", "Thursday"])
        self.assertEqual(self.names("2026-12-24T11:00:00Z"), ["Thursday"])
        self.assertEqual(self.names("2026-12-24T22:49:00Z"), ["Thursday"])
        self.assertIsNone(self.names("2026-12-24T23:00:00Z", issued="2026-12-24T00:00:00Z"))

    def test_text_issued_after_midnight_starts_with_the_night_before(self):
        self.assertEqual(self.names("2026-12-24T07:00:00Z", "2026-12-24T06:30:00Z"), ["Tonight", "Thursday"])
        self.assertEqual(self.names("2026-12-24T11:30:00Z", "2026-12-24T06:30:00Z"), ["Thursday"])

    def test_source_line(self):
        f = nearest(reply(place("Toronto", 43.65, -79.38)))
        self.assertEqual(f.source_line("C", "km", EVENING, EASTERN_ZONE),
                         "Environment Canada, for Toronto. Temperatures in Celsius, updated 5:50 PM.")
        f = nearest(reply(place("Barrie", 44.38, -79.7)), reach=100)
        self.assertEqual(f.source_line("F", "mi", EVENING, EASTERN_ZONE),
                         "Environment Canada, for Barrie, 53 miles away. Temperatures in Celsius, "
                         "updated 5:50 PM. Fahrenheit added by WeatherFast.")


class FahrenheitTests(unittest.TestCase):
    def test_follows_the_services_wording(self):
        for temperature, chill, expected in (
                ("Low 9.", None, "In Fahrenheit: low 48."),
                ("High zero.", None, "In Fahrenheit: high 32."),
                ("High plus 1.", None, "In Fahrenheit: high 34."),
                ("High 8 with temperature falling to minus 2 in the afternoon.", None,
                 "In Fahrenheit: high 46 with temperature falling to 28 in the afternoon."),
                ("Low minus 6 except minus 12 near the Trans-Canada Highway.", None,
                 "In Fahrenheit: low 21 except 10 near the Trans-Canada Highway."),
                ("Low minus 23.", "Wind chill minus 23 this evening and minus 30 overnight. Risk of frostbite.",
                 "In Fahrenheit: low minus 9. Wind chill minus 9 this evening and minus 22 overnight."),
                (None, None, None), ("Temperature falling.", None, None)):
            self.assertEqual(S.fahrenheit(temperature, chill), expected)

    def test_numbers_that_are_not_temperatures(self):
        for sentence in ("High 12 except 8 north of Highway 7.", "Temperature falling to 3 after 4 PM.",
                         "Temperature falling to 3 after 4 p.m.", "High 5 within 10 km of the lake."):
            self.assertIsNone(S.fahrenheit(sentence, None), sentence)

    def test_only_for_people_who_use_it(self):
        thursday = nearest(reply(place("Toronto", 43.65, -79.38))).periods[1]
        words = "Thursday: Periods of rain. Temperature falling to minus 1 in the afternoon."
        self.assertEqual(thursday.line("C"), words)
        self.assertEqual(thursday.line("F"),
                         words + " In Fahrenheit: temperature falling to 30 in the afternoon.")


class SectionTests(unittest.TestCase):
    NOW = utc("2026-12-23T04:00:00Z")

    def section(self, state="ok", **more):
        return U.section_lines(state, S.parse_us(US) if state == "ok" else None, now=self.NOW, **more)

    def test_two_periods_then_the_whole_week(self):
        lines, actions = self.section()
        self.assertEqual(lines[0], U.HEADING)
        self.assertEqual([line.split(":")[0] for line in lines[2:4]], ["Tonight", "Saturday"])
        self.assertEqual({lines[i]: a for i, a in actions.items()},
                         {"Press Enter here to show the whole week.": U.SHOW_WEEK})
        lines, actions = self.section(show_week=True)
        self.assertTrue(lines[4].startswith("Saturday Night: "))
        self.assertEqual({lines[i]: a for i, a in actions.items()},
                         {"Press Enter here to show less.": U.SHOW_LESS})

    def test_other_states(self):
        self.assertEqual(self.section("off"), ([], {}))
        self.assertIn("Loading the detailed forecast...", self.section("loading")[0])
        self.assertIn("None here.", self.section("none", message="None here.")[0])
        lines, actions = self.section("error", message="Why.")
        self.assertIn("Reason: Why.", lines)
        self.assertEqual({lines[i]: a for i, a in actions.items()},
                         {"Press Enter here to try again.": U.RETRY})

    def test_text_that_is_all_over_is_a_failed_load(self):
        lines, actions = U.section_lines("ok", S.parse_us(US), now=utc("2027-01-10T00:00:00Z"))
        self.assertIn("Couldn't load the detailed forecast.", lines)
        self.assertEqual(list(actions.values()), [U.RETRY])

    def test_goes_between_today_and_hourly(self):
        settings = default_config()
        self.assertTrue(settings["current"]["detailed_forecast"])
        data = {"current": {"time": "2026-12-22T21:00", "temperature_2m": 8},
                "hourly": {"time": ["2026-12-22T21:00"], "temperature_2m": [8]}, "daily": {}}
        lines = build_full_weather_lines("X", data, settings, Formatter(settings), self.section()[0])
        order = [lines.index(h) for h in ("CURRENT", U.HEADING, "HOURLY")]
        self.assertEqual(order, sorted(order))


class UpdateInPlaceTests(unittest.TestCase):
    def check(self, old, new, selected, expected):
        edits, selection = plan(old, new, selected)
        rows = list(old)
        for start, end, added in edits:
            rows[start:end] = added
        self.assertEqual(rows, new)
        self.assertEqual(selection, expected)
        return edits

    def test_rows_that_stay_are_not_touched(self):
        edits = self.check(["title", "now", "loading", "hourly"], ["title", "now", "a", "b", "hourly"], 3, 4)
        self.assertEqual(edits, [(2, 3, ["a", "b"])])
        self.assertEqual(self.check(["a", "b"], ["a", "b"], 1, 1), [])

    def test_a_replaced_row_gives_way_to_what_took_its_place(self):
        self.check(["h", "loading", "z"], ["h", "source", "a", "z"], 1, 1)
        self.check(["h", "a", "b", "more", "z"], ["h", "a", "b", "c", "d", "less", "z"], 3, 3)
        self.check(["h", "a", "b", "c", "d", "less", "z"], ["h", "a", "b", "more", "z"], 5, 3)
        self.check(["h", "failed", "why", "retry"], ["h", "loading"], 3, 1)

    def test_rows_added_above_and_removed(self):
        self.check(["title", "now"], ["title", "alert", "now"], 1, 2)
        self.check(["a", "b", "c"], ["a", "b"], 2, 1)
        self.check(["a", "a", "b"], ["x", "a", "a", "b"], 1, 2)


if __name__ == "__main__":
    unittest.main()
