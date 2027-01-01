"""CityStore.add_many saves once; FetchManager.shutdown drops queued work."""
import json
import os
import tempfile
import threading
import unittest
from unittest import mock

from fastweather.models.city import CityStore
from fastweather.services import fetch_manager


class AddManyTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.path = os.path.join(self.dir.name, "city.json")
        self.store = CityStore(self.path)
        self.store.cities = {"Madison, Wisconsin": [43.07, -89.4]}

    def test_adds_new_skips_existing_and_repeats_in_order(self):
        added, skipped = self.store.add_many([
            ("Algoma, Wisconsin", 44.6, -87.4),
            ("Madison, Wisconsin", 43.07, -89.4),
            ("Mobile, Alabama", 30.7, -88.0),
            ("Algoma, Wisconsin", 44.6, -87.4),
        ])
        self.assertEqual(added, ["Algoma, Wisconsin", "Mobile, Alabama"])
        self.assertEqual(skipped, 2)
        self.assertEqual(self.store.names(),
                         ["Madison, Wisconsin", "Algoma, Wisconsin", "Mobile, Alabama"])

    def test_saves_once_and_the_file_holds_every_city(self):
        items = [(f"City {i}", float(i), float(-i)) for i in range(300)]
        with mock.patch.object(CityStore, "save", autospec=True,
                               side_effect=CityStore.save) as save:
            self.store.add_many(items)
        self.assertEqual(save.call_count, 1)
        with open(self.path) as f:
            self.assertEqual(len(json.load(f)), 301)

    def test_nothing_new_does_not_save(self):
        with mock.patch.object(CityStore, "save") as save:
            added, skipped = self.store.add_many([("Madison, Wisconsin", 43.07, -89.4)])
        self.assertEqual((added, skipped), ([], 1))
        save.assert_not_called()


class ShutdownTests(unittest.TestCase):
    def test_queued_work_is_dropped(self):
        # No wx objects at all: building a real event with no wx.App, on a
        # worker thread, crashed Python at exit (seen in CI as exit code 1).
        with mock.patch.object(fetch_manager.wx, "PostEvent"), \
                mock.patch.object(fetch_manager, "FetchResultEvent"):
            fm = fetch_manager.FetchManager(target_window=None, max_workers=1)
            gate = threading.Event()
            started = threading.Event()
            ran = []

            def blocker():
                started.set()
                gate.wait(5)

            fm.submit("a", blocker)
            started.wait(5)
            for i in range(20):
                fm.submit("q", lambda i=i: ran.append(i))
            fm.shutdown()
            gate.set()
            fm.executor.shutdown(wait=True)
        self.assertEqual(ran, [])


if __name__ == "__main__":
    unittest.main()
