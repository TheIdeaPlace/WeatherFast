"""Browse Cities rows and its background-result gate. No windows are created:
these are module-level helpers (importing wx doesn't open anything)."""
import types
import unittest

from fastweather.ui.dialogs.location_browser import _deliver, fill_choice, row_label


def _city(**kw):
    c = {"display": "Algoma, Wisconsin, United States", "row": None, "badge": "",
         "failed": False}
    c.update(kw)
    return c


class RowLabelTests(unittest.TestCase):
    def test_loading_like_your_cities(self):
        self.assertEqual(row_label(_city()), "Algoma, Wisconsin, United States - Loading...")

    def test_weather_row_and_badge(self):
        c = _city(row="Algoma, Wisconsin, United States - 45°F, Overcast",
                  badge="  [SEVERE: Gale Warning]")
        self.assertEqual(row_label(c),
                         "Algoma, Wisconsin, United States - 45°F, Overcast  [SEVERE: Gale Warning]")

    def test_failed(self):
        self.assertEqual(row_label(_city(failed=True)),
                         "Algoma, Wisconsin, United States - weather unavailable")


class DeliverTests(unittest.TestCase):
    def setUp(self):
        self.calls = []
        self.state = types.SimpleNamespace(alive=True, gen=3)

    def fn(self, *args):
        self.calls.append(args)

    def test_current_result_runs(self):
        _deliver(self.state, 3, self.fn, "a", 1)
        self.assertEqual(self.calls, [("a", 1)])

    def test_stale_generation_is_dropped(self):
        # Another region was loaded after this fetch started.
        _deliver(self.state, 2, self.fn, "a")
        self.assertEqual(self.calls, [])

    def test_closed_dialog_is_dropped(self):
        self.state.alive = False
        _deliver(self.state, 3, self.fn, "a")
        self.assertEqual(self.calls, [])


class _FakeChoice:
    def __init__(self):
        self.appends = []
        self.selection = None

    def Append(self, items):
        self.appends.append(items)

    def SetSelection(self, i):
        self.selection = i


class FillChoiceTests(unittest.TestCase):
    """The drop-downs are filled in one call: row by row froze Browse for
    seconds under JAWS before it opened."""

    def test_one_call_prompt_first_and_selected(self):
        c = _FakeChoice()
        fill_choice(c, "-- Select a State --", ["Alabama", "Alaska"])
        self.assertEqual(c.appends, [["-- Select a State --", "Alabama", "Alaska"]])
        self.assertEqual(c.selection, 0)

    def test_takes_any_iterable(self):
        c = _FakeChoice()
        fill_choice(c, "-- Select a List --", (x for x in ["Bridges"]))
        self.assertEqual(c.appends, [["-- Select a List --", "Bridges"]])

    def test_no_items_leaves_the_prompt(self):
        c = _FakeChoice()
        fill_choice(c, "-- Select a List --", [])
        self.assertEqual(c.appends, [["-- Select a List --"]])
        self.assertEqual(c.selection, 0)


if __name__ == "__main__":
    unittest.main()
