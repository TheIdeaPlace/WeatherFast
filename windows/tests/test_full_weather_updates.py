"""How Full Weather puts together parts that arrive separately: alerts, the forecast
and the detailed forecast. The real MainFrame and list code runs on stand-ins for
the window and the list box, so no window opens and nothing is fetched."""

import types
import unittest
from datetime import datetime, timedelta, timezone
from unittest import mock

import wx

from fastweather.app import MainFrame
from fastweather.models.alert import WeatherAlert
from fastweather.models.detailed_forecast import DetailedForecast, Period
from fastweather.models.settings import default_config
from fastweather.ui import detailed_forecast as U
from fastweather.ui.accessible_list import AccessibleLinesPanel
from fastweather.ui.formatters import Formatter

MONONA = ("Monona, Wisconsin, United States", 43.07, -89.38)
TORONTO = ("Toronto, Ontario, Canada", 43.65, -79.38)
DATA = {"utc_offset_seconds": -21600,
        "current": {"time": "2026-12-27T18:45", "temperature_2m": 1.0, "weather_code": 3},
        "hourly": {"time": [f"2026-12-27T{h:02}:00" for h in range(24)],
                   "temperature_2m": [float(h) for h in range(24)]},
        "daily": {"time": ["2026-12-27", "2026-12-28"],
                  "temperature_2m_max": [3.0, 4.0], "temperature_2m_min": [-3.0, -4.0]}}
WEEK = "Press Enter here to show the whole week."
LESS = "Press Enter here to show less."
AGAIN = "Press Enter here to try again."
LOADING = "Loading the detailed forecast..."


def text(tag="", unit="F", place=None):
    end = datetime.now(timezone.utc) + timedelta(days=1)
    return DetailedForecast(
        tuple(Period(f"Day {n}", f"Sunny{tag}.", end) for n in range(1, 5)), None, unit, place)


def alert(event):
    return WeatherAlert(event, "Severe", f"{event} issued", "", "", "", "", "Dane")


class ListBox:
    """Like the Windows control: rows added or removed above the selection move it,
    and removing the selected row clears it. Rows added above leave ``caret``, where
    the arrow keys start, behind (test_accessible_list_ui.py shows the real one do it)."""

    def __init__(self):
        self.rows, self.sel, self.caret, self.selections_set = [], wx.NOT_FOUND, 0, 0

    def GetStrings(self):
        return list(self.rows)

    def GetCount(self):
        return len(self.rows)

    def GetSelection(self):
        return self.sel

    def SetSelection(self, n):
        assert 0 <= n < len(self.rows)
        self.sel = self.caret = n
        self.selections_set += 1

    def Clear(self):
        self.rows, self.sel, self.caret = [], wx.NOT_FOUND, 0

    def Append(self, rows):
        self.rows += [rows] if isinstance(rows, str) else rows

    def InsertItems(self, rows, at):
        self.rows[at:at] = rows
        if self.sel >= at:
            self.sel += len(rows)

    def Delete(self, n):
        del self.rows[n]
        if self.caret > n:
            self.caret -= 1
        if self.sel == n:
            self.sel = wx.NOT_FOUND
        elif self.sel > n:
            self.sel -= 1


class Lines:
    """AccessibleLinesPanel's own code on the stand-in list box."""

    def __init__(self):
        self.listbox, self._row_data, self._on_activate = ListBox(), {}, None

    def set_focus(self):
        pass

    def __getattr__(self, name):
        return types.MethodType(AccessibleLinesPanel.__dict__[name], self)


class Window:
    """MainFrame's own code, with only the state Full Weather uses."""

    def __init__(self, city):
        self.settings = default_config()
        self.settings["units"]["temperature"] = "F"
        self.fmt = Formatter(self.settings)
        self.book, self.statusbar, self.lbl_full_title = mock.Mock(), mock.Mock(), mock.Mock()
        self.book.GetSelection.return_value = 0
        self.book.SetSelection.side_effect = (
            lambda n: setattr(self.book.GetSelection, "return_value", n))
        self.city_list, self.cities = mock.Mock(), mock.Mock()
        self.city_list.GetSelection.return_value = 0
        self.fetch = mock.Mock()
        self.SetTitle = mock.Mock()
        self.full_display = Lines()
        self.full_display.set_activate_handler(self._open_row)
        self._detailed_seq = self._full_alerts_seq = 0
        self.full_alert_state, self.full_alerts, self.full_alert_error = "off", [], ""
        self.open(city)

    def _is_us_coord(self, lat, lon):
        return MainFrame._is_us_coord(lat, lon)

    def __getattr__(self, name):
        value = MainFrame.__dict__.get(name)
        if not isinstance(value, types.FunctionType):
            raise AttributeError(name)
        return types.MethodType(value, self)

    # What a person does
    def open(self, city):
        self.book.SetSelection(0)
        self._city_key_at = lambda index: city[0]
        self.cities.coords.return_value = city[1:]
        self.on_full_weather(None)

    def go_to(self, row):
        self.full_display.listbox.SetSelection(self.rows.index(row))

    def enter(self, row):
        self.go_to(row)
        return self.full_display._activate()

    @property
    def rows(self):
        return self.full_display.listbox.rows

    @property
    def row(self):
        return self.rows[self.full_display.listbox.sel]

    @property
    def section(self):
        start = self.rows.index(U.HEADING)
        return self.rows[start:next(i for i, r in enumerate(self.rows) if r.startswith("HOURLY"))]

    # What arrives
    def asked(self, kind="detailed_forecast"):
        """The numbers (or cities) of the requests made so far."""
        return [c.kwargs["request_id"] for c in self.fetch.submit.call_args_list
                if c.args[0] == kind]

    def weather(self):
        self.on_full_weather_ready(self.current_full_city[0], DATA)

    def detailed(self, result=None, error=None, seq=None):
        self._on_detailed(seq or self.asked()[-1], result, error)

    def alerts(self, *found, error=None, seq=None):
        self._on_full_alerts(seq or self.asked("full_alerts")[-1], list(found), error)


class FullWeatherUpdateTests(unittest.TestCase):
    def setUp(self):
        reader = mock.patch("fastweather.ui.accessible_list.caret", lambda listbox: listbox.caret)
        reader.start()
        self.addCleanup(reader.stop)
        self.w = Window(MONONA)

    def hourly_row(self):
        start = next(i for i, r in enumerate(self.w.rows) if r.startswith("HOURLY"))
        return self.w.rows[start + 2]

    def test_enter_acts_on_its_own_row_whichever_part_comes_first(self):
        first, second = alert("Winter Storm Warning"), alert("Wind Advisory")
        for order in ("alerts first", "alerts last"):
            with self.subTest(order):
                w = Window(MONONA)
                w._open_alert = mock.Mock()
                if order == "alerts first":
                    w.alerts(first, second)
                w.weather()
                w.detailed(text())
                if order == "alerts last":
                    w.alerts(first, second)
                at = w.rows.index("ALERTS")
                self.assertTrue(w.enter(w.rows[at + 2]))
                w._open_alert.assert_called_once_with(second)
                self.assertTrue(w.enter(WEEK))
                self.assertEqual(len(w.section), 7)  # heading, source, four days, less
                self.assertFalse(w.enter(w.rows[0]))

    def test_show_week_and_less(self):
        self.w.weather()
        self.w.detailed(text())
        self.assertEqual(self.w.section[2:], ["Day 1: Sunny.", "Day 2: Sunny.", WEEK])
        self.w.enter(WEEK)
        self.assertEqual(self.w.row, "Day 3: Sunny.")  # the first new day
        self.w.enter(LESS)
        self.assertEqual(self.w.section[2:], ["Day 1: Sunny.", "Day 2: Sunny.", WEEK])
        self.assertEqual(self.w.row, WEEK)

    def test_late_parts_keep_the_place(self):
        listbox = self.w.full_display.listbox
        self.w.weather()
        here = self.hourly_row()
        self.w.go_to(here)
        self.w.detailed(text())
        self.w.alerts(alert("Winter Storm Warning"), alert("Wind Advisory"))
        self.assertEqual(self.w.row, here)
        self.assertEqual(listbox.caret, listbox.sel)

    def test_late_parts_below_never_select_the_row_again(self):
        # Selecting it makes a screen reader read it again
        self.w.weather()
        self.w.go_to("CURRENT")
        before = self.w.full_display.listbox.selections_set
        self.w.detailed(text())
        self.assertEqual(self.w.full_display.listbox.selections_set, before)

    def test_refresh_keeps_the_place_among_alerts(self):
        first, second = alert("Winter Storm Warning"), alert("Wind Advisory")
        self.w.alerts(first, second)
        self.w.weather()
        self.w.detailed(text())
        here = self.w.rows[self.w.rows.index("ALERTS") + 2]
        self.w.go_to(here)
        self.w.on_refresh(None)
        self.w.weather()
        self.assertEqual(self.w.row, here)
        self.assertNotIn(LOADING, self.w.rows)
        self.w.alerts(first, second)
        self.assertEqual(self.w.row, here)

    def test_a_failed_alert_check_after_a_refresh_never_shows_old_alerts(self):
        self.w.alerts(alert("Wind Advisory"))
        self.w.weather()
        self.w.on_refresh(None)
        self.w.weather()
        self.w.alerts(error="No connection")
        self.assertEqual(self.w.full_alerts, [])
        self.assertFalse([r for r in self.w.rows if "Wind Advisory" in r])
        self.assertIn("Press Enter here to check again.", self.w.rows)

    def test_an_older_alert_check_never_replaces_a_newer_one(self):
        self.w.weather()
        old = self.w.asked("full_alerts")[-1]
        self.w.on_refresh(None)
        self.w.alerts(alert("Tornado Warning"))
        self.w.alerts(error="Timed out", seq=old)
        self.w.alerts(seq=old)
        self.assertEqual([a.event for a in self.w.full_alerts], ["Tornado Warning"])
        self.assertEqual(self.w.full_alert_state, "ok")

        old = self.w.asked("full_alerts")[-1]
        self.w.on_refresh(None)
        self.w.alerts(error="No connection")
        self.w.alerts(alert("Wind Advisory"), seq=old)
        self.assertEqual(self.w.full_alert_state, "error")

        old = self.w.asked("full_alerts")[-1]
        self.w.open(TORONTO)  # no check there
        self.w.alerts(alert("Wind Advisory"), seq=old)
        self.assertEqual(self.w.full_alerts, [])

    def test_opening_a_city_starts_without_the_last_ones_alerts(self):
        self.w.alerts(alert("Wind Advisory"))
        self.w.weather()
        self.w.open(("Madison, Wisconsin, United States", 43.07, -89.4))
        self.assertEqual((self.w.full_alert_state, self.w.full_alerts), ("loading", []))

    def test_older_replies_are_dropped(self):
        self.w.weather()
        old = self.w.asked()[-1]
        self.w.on_refresh(None)
        self.w.weather()
        self.w.detailed(text(" old"), seq=old)
        self.assertIn(LOADING, self.w.rows)
        self.w.detailed(text(" new"))
        self.w.detailed(text(" old"), seq=old)
        self.assertIn("Day 1: Sunny new.", self.w.rows)
        # and one for the city before this one
        old = self.w.asked()[-1]
        self.w.open(TORONTO)
        self.w.detailed(text(" old"), seq=old)
        self.assertNotIn("Day 1: Sunny old.", self.w.rows)

    def test_a_failed_refresh_keeps_the_text(self):
        self.w.weather()
        self.w.detailed(text())
        self.w.on_refresh(None)
        self.w.weather()
        self.w.detailed(error="No connection")
        self.assertIn("Day 1: Sunny.", self.w.rows)
        self.assertNotIn(AGAIN, self.w.rows)

    def test_retry_that_fails_again_then_works(self):
        self.w.weather()
        self.w.detailed(error="No connection")
        for _ in range(2):
            asked = len(self.w.asked())
            self.assertTrue(self.w.enter(AGAIN))
            self.assertEqual(len(self.w.asked()), asked + 1)
            self.assertEqual(self.w.row, LOADING)
            self.w.detailed(error="No connection")
        self.w.enter(AGAIN)
        self.w.detailed(text())
        self.assertTrue(self.w.row.startswith("National Weather Service."))

    def test_other_days_have_no_section_and_today_gets_what_arrived_meanwhile(self):
        self.w.weather()
        self.w.nav_day(1)
        self.assertNotIn(U.HEADING, self.w.rows)
        self.w.detailed(text())
        self.assertNotIn(U.HEADING, self.w.rows)
        self.w.nav_day(0)
        self.assertIn("Day 1: Sunny.", self.w.rows)

    def test_changing_the_unit_never_shows_text_in_the_old_one(self):
        self.w.weather()
        self.w.detailed(text())
        old = self.w.asked()[-1]
        self.w.settings["units"]["temperature"] = "C"
        self.w.weather()
        self.assertIn(LOADING, self.w.rows)
        self.w.detailed(text(" old"), seq=old)
        self.assertIn(LOADING, self.w.rows)
        self.w.detailed(text(unit="C"))
        self.assertIn("Celsius", self.w.section[1])

    def test_no_request_when_turned_off_or_outside_the_two_countries(self):
        self.w.settings["current"]["detailed_forecast"] = False
        self.w.weather()
        self.assertEqual(self.w.asked(), [])
        self.assertNotIn(U.HEADING, self.w.rows)
        w = Window(("London, England, United Kingdom", 51.5, -0.13))
        w.weather()
        self.assertEqual(w.asked(), [])
        self.assertNotIn(U.HEADING, w.rows)

    def test_copied_report_leaves_out_the_rows_that_only_do_something(self):
        w = Window(TORONTO)
        w.weather()
        w.detailed(text(unit="C", place="Toronto"))
        report = w._report_text()
        self.assertIn("Day 2: Sunny.", report)
        self.assertIn("Data Server End-use Licence", report)
        self.assertNotIn("Press Enter", report)


if __name__ == "__main__":
    unittest.main()
