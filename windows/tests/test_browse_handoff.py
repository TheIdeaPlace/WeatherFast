"""What Browse hands the main list when cities are added. No windows."""
import unittest

from fastweather import browse_handoff as bh

DATA = {"current": {"temperature_2m": 7.0}}


def row(**kw):
    c = {"data": DATA, "fetched": 1000.0, "badge": "", "alerts_checked": False,
         "alerts_at": 1000.0}
    c.update(kw)
    return c


class EntryTests(unittest.TestCase):
    def test_fresh_weather_without_an_alert_check(self):
        self.assertEqual(bh.entry(row(), 1010.0), {"data": DATA, "badge": None})

    def test_checked_alerts_carry_their_marker_even_when_empty(self):
        self.assertEqual(bh.entry(row(alerts_checked=True), 1010.0)["badge"], "")
        e = bh.entry(row(alerts_checked=True, badge="  [SEVERE: Gale Warning]"), 1010.0)
        self.assertEqual(e["badge"], "  [SEVERE: Gale Warning]")

    def test_an_old_alert_check_is_not_handed_over(self):
        # Weather refetched on a reload; the alert check is from long before.
        c = row(fetched=5000.0, alerts_checked=True, badge="  [MINOR: Frost Advisory]")
        self.assertIsNone(bh.entry(c, 5010.0)["badge"])
        no_time = row(alerts_checked=True)
        del no_time["alerts_at"]
        self.assertIsNone(bh.entry(no_time, 1010.0)["badge"])

    def test_no_weather_or_too_old_hands_over_nothing(self):
        self.assertIsNone(bh.entry(row(data=None), 1010.0))
        self.assertIsNone(bh.entry({"badge": "", "alerts_checked": True}, 1010.0))
        self.assertIsNone(bh.entry(row(), 1000.0 + bh.MAX_AGE + 1))
        self.assertIsNotNone(bh.entry(row(), 1000.0 + bh.MAX_AGE))


class PlanTests(unittest.TestCase):
    def text(self, name, data):
        return None if data is None or data.get("bad") else f"{name} - 45°F"

    def test_each_case(self):
        handed = {
            "Algoma": {"data": DATA, "badge": "  [MINOR: Frost Advisory]"},
            "Mobile": {"data": DATA, "badge": None},
            "Odd": {"data": {"bad": True}, "badge": ""},
            "Golden Gate Bridge, San Francisco": {"data": DATA, "badge": ""},
        }
        added = ["Algoma", "Mobile", "Odd", "Nowhere", "Golden Gate Bridge, San Francisco"]
        p = bh.plan_add(added, handed, self.text)
        self.assertEqual(p.texts, {"Algoma": "Algoma - 45°F", "Mobile": "Mobile - 45°F",
                                   "Golden Gate Bridge, San Francisco":
                                       "Golden Gate Bridge, San Francisco - 45°F"})
        self.assertEqual(p.badges, {"Algoma": "  [MINOR: Frost Advisory]",
                                    "Golden Gate Bridge, San Francisco": ""})
        # No usable weather: fetched (alerts follow the weather, as always)
        self.assertEqual(p.fetch_weather, ["Odd", "Nowhere"])
        # Weather handed over, alerts never checked by Browse
        self.assertEqual(p.check_alerts, ["Mobile"])

    def test_only_added_names_are_touched(self):
        # A city already in the list (skipped by add_many) isn't in ``added``,
        # so its row is neither overwritten nor refetched.
        p = bh.plan_add([], {"Madison": {"data": DATA, "badge": ""}}, self.text)
        self.assertEqual(p, bh.Plan({}, {}, [], []))


if __name__ == "__main__":
    unittest.main()
