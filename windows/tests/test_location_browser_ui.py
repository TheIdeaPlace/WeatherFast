"""Builds the real Browse dialog with wxPython and checks its drop-downs.

Skipped when wxPython can't be imported or no display is available. No
region is loaded, so nothing touches the network.
"""

import unittest

try:
    import wx
except Exception as exc:  # noqa: BLE001
    raise unittest.SkipTest(f"wxPython not available: {exc}")

from fastweather.ui.dialogs.location_browser import LocationBrowserDialog

_app = None


def setUpModule():
    global _app
    _app = wx.GetApp()
    if _app is None:
        try:
            _app = wx.App(False)
        except BaseException as exc:  # noqa: BLE001 - wx may SystemExit without a display
            raise unittest.SkipTest(f"No display for wxPython: {exc}")
    if not _app.IsDisplayAvailable():
        raise unittest.SkipTest("No display for wxPython")


def _city(name, state="", country="United States"):
    return {"name": name, "lat": 1.0, "lon": 2.0, "state": state, "country": country}


US = {"Wisconsin": [_city("Algoma", "Wisconsin")], "Alabama": [_city("Mobile", "Alabama")]}
INTL = {"Japan": [_city("Tokyo", country="Japan")], "Chile": [_city("Arica", country="Chile")]}
PLACES = [
    {"name": "Bridges", "description": "Famous bridges.",
     "places": [{"name": "Golden Gate Bridge", "city": "San Francisco",
                 "state": "California", "lat": 37.8, "lon": -122.5,
                 "country": "United States"}]},
    {"name": "Beaches", "description": "Famous beaches.",
     "places": [{"name": "Bondi Beach", "lat": -33.9, "lon": 151.3, "country": "Australia"}]},
]


def _strings(choice):
    return [choice.GetString(i) for i in range(choice.GetCount())]


class LocationBrowserUITests(unittest.TestCase):
    def make(self, **kw):
        args = dict(us_cities_cache=US, intl_cities_cache=INTL,
                    favorites=[{"kind": "us", "region": "Wisconsin"}],
                    place_categories=PLACES)
        args.update(kw)
        d = LocationBrowserDialog(None, **args)
        self.addCleanup(d.Destroy)
        return d

    def test_drop_downs_prompt_first_sorted_and_selected(self):
        d = self.make()
        self.assertEqual(_strings(d.state_choice),
                         ["-- Select a State --", "Alabama", "Wisconsin"])
        self.assertEqual(_strings(d.country_choice),
                         ["-- Select a Country --", "Chile", "Japan"])
        self.assertEqual(d.places_choice.GetCount(), 3)
        self.assertEqual(d.places_choice.GetString(0), "-- Select a List --")
        for c in (d.state_choice, d.country_choice, d.places_choice):
            self.assertEqual(c.GetSelection(), 0)
        self.assertEqual(d.fav_list.GetStrings(), ["US: Wisconsin"])

    def test_places_row_matches_its_list(self):
        # Row 0 is the prompt, so row n is place_categories[n - 1].
        d = self.make()
        d.places_choice.SetSelection(2)
        d._on_places_choice(None)
        self.assertEqual(d.places_desc.GetValue(), "Famous beaches.")

    def test_row_label_updates_the_right_row_after_refill(self):
        d = self.make()
        lst = d.cities_list
        a, b, c = {"n": "a"}, {"n": "b"}, {"n": "c"}
        for x in (a, b):
            lst.Append(x["n"], x)
        lst.Clear()                       # a re-sort refills the list
        for x in (b, a):
            lst.Append(x["n"], x)
        lst.SetLabelFor(a, "a - 45°F")
        lst.SetLabelFor(c, "not in the list")   # ignored
        self.assertEqual([lst.GetItemText(i) for i in range(lst.GetCount())],
                         ["b", "a - 45°F"])

    def test_adding_hands_over_the_weather_browse_has(self):
        d = self.make()
        d._fetch_weather = lambda kind, cities: None   # no network
        d._load_region("us", "Wisconsin")
        d._load_region("us", "Alabama")
        d._load_region("us", "Wisconsin")
        algoma = d.loaded_cities[0]
        data = {"current": {"temperature_2m": 7.0}}
        d._weather_ready([algoma], [data])
        d.cities_list.Check(0, True)
        d.EndModal = lambda code: None
        d.on_add_cities(None)
        self.assertEqual(d.get_selected_cities(),
                         [("Algoma, Wisconsin, United States", 1.0, 2.0)])
        self.assertEqual(d.get_handoff(),
                         {"Algoma, Wisconsin, United States": {"data": data, "badge": None}})

    def test_no_weather_yet_hands_over_nothing(self):
        d = self.make()
        d._fetch_weather = lambda kind, cities: None
        d._load_region("us", "Wisconsin")
        d._weather_ready([d.loaded_cities[0]], [None])   # that city's fetch failed
        d.cities_list.Check(0, True)
        d.EndModal = lambda code: None
        d.on_add_cities(None)
        self.assertEqual(len(d.get_selected_cities()), 1)
        self.assertEqual(d.get_handoff(), {})

    def test_a_place_is_handed_over_under_its_saved_name(self):
        d = self.make()
        d._fetch_weather = lambda kind, cities: None
        d._load_region("places", "Bridges")
        data = {"current": {"temperature_2m": 12.0}}
        d._weather_ready([d.loaded_cities[0]], [data])
        d.cities_list.Check(0, True)
        d.EndModal = lambda code: None
        d.on_add_cities(None)
        (name, _, _), = d.get_selected_cities()
        self.assertEqual(list(d.get_handoff()), [name])
        self.assertEqual(name, "Golden Gate Bridge, San Francisco")  # saved with its town

    def test_empty_caches_leave_drop_downs_empty(self):
        d = self.make(us_cities_cache={}, intl_cities_cache={}, favorites=[])
        self.assertEqual(d.state_choice.GetCount(), 0)
        self.assertEqual(d.country_choice.GetCount(), 0)
        self.assertEqual(d.fav_list.GetCount(), 0)


if __name__ == "__main__":
    unittest.main()
