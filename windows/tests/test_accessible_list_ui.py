"""Updates a real list box in place and checks where the arrow keys would start.

Needs a display, so it's skipped without one. The frame is never shown.
"""

import unittest

try:
    import wx
except Exception as exc:  # noqa: BLE001
    raise unittest.SkipTest(f"wxPython not available: {exc}")

from fastweather.ui.accessible_list import AccessibleLinesPanel, caret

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


class UpdateInPlaceTests(unittest.TestCase):
    def setUp(self):
        self.frame = wx.Frame(None)
        self.panel = AccessibleLinesPanel(self.frame, activatable=True)
        self.listbox = self.panel.listbox

    def tearDown(self):
        self.frame.Destroy()

    def check(self, old, new, on, expected):
        self.panel.set_lines(old)
        self.listbox.SetSelection(old.index(on))
        self.assertEqual(caret(self.listbox), old.index(on))
        self.panel.set_lines(new, keep_selection=True)
        self.assertEqual(self.listbox.GetStrings(), new)
        self.assertEqual(self.listbox.GetStringSelection(), expected)
        self.assertEqual(caret(self.listbox), self.listbox.GetSelection())

    def test_windows_leaves_the_arrow_keys_behind(self):
        # Why set_lines has to move them itself
        self.panel.set_lines(["a", "b", "c"])
        self.listbox.SetSelection(1)
        self.listbox.InsertItems(["x", "y"], 0)
        self.assertEqual(self.listbox.GetSelection(), 3)
        self.assertNotEqual(caret(self.listbox), 3)

    def test_rows_added_above(self):
        self.check(["title", "checking", "wind", "hourly"],
                   ["title", "couldn't", "why", "again", "wind", "hourly"], "wind", "wind")

    def test_a_row_replaced_above(self):
        self.check(["title", "checking", "wind"], ["title", "none", "wind"], "wind", "wind")

    def test_rows_removed_above(self):
        self.check(["title", "a", "b", "wind"], ["title", "wind"], "wind", "wind")

    def test_rows_added_below(self):
        self.check(["title", "wind", "loading"], ["title", "wind", "x", "y"], "wind", "wind")

    def test_the_current_row_replaced(self):
        self.check(["title", "loading", "hourly"], ["title", "source", "today", "hourly"],
                   "loading", "source")

    def test_above_and_below_together(self):
        self.check(["title", "checking", "wind", "loading", "hourly"],
                   ["title", "a1", "a2", "wind", "source", "today", "hourly"], "wind", "wind")


if __name__ == "__main__":
    unittest.main()
