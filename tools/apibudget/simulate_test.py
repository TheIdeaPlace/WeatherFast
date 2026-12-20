"""Offline tests for simulate.py: no network."""
import sys
import threading
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import simulate as sim  # noqa: E402

REPO = Path(__file__).resolve().parents[2]
MADISON = (43.07, -89.38)


class CostFormula(unittest.TestCase):
    """Matches costs measured from the free API's X-RateLimit-Cost header on 2026-12-19."""

    def cost(self, kind, n=1):
        return sim.model_cost(sim.Req(sim.FORECAST, sim.PARAMS[kind], [MADISON] * n))

    def test_measured_costs(self):
        self.assertAlmostEqual(self.cost("full"), 5.0285714, places=5)
        self.assertAlmostEqual(self.cost("light"), 2.3)
        for kind in ("basic", "tile", "daylight", "widget"):
            self.assertEqual(self.cost(kind), 1.0, kind)

    def test_multi_location_costs_per_location(self):
        self.assertAlmostEqual(self.cost("full", 20), 100.571428, places=4)
        self.assertEqual(self.cost("basic", 50), 50.0)

    def test_archive_single_day(self):
        req = sim.Req(sim.ARCHIVE, {"daily": "weather_code,temperature_2m_max", "start_date": "2000-01-01",
                                    "end_date": "2000-01-01"}, [MADISON])
        self.assertEqual(sim.model_cost(req), 1.0)


class Requests(unittest.TestCase):
    def test_url_lists_every_location(self):
        url = sim.Req(sim.FORECAST, sim.PARAMS["tile"], [(1, 2), (3.5, -4)]).url()
        self.assertIn("latitude=1.0000,3.5000", url)
        self.assertIn("longitude=2.0000,-4.0000", url)
        self.assertTrue(url.startswith("https://api.open-meteo.com/v1/forecast?"))
        self.assertNotIn("apikey", url)

    def test_cold_open_today_is_light_plus_full_per_city(self):
        data = sim.load_data(REPO, 10)
        stages = sim.action_stages("key-removed", "cold_open", data)
        self.assertEqual([len(st.reqs) for st in stages], [10, 10])
        self.assertEqual([s.concurrency for s in stages], [1, 10])
        total = sum(sim.model_cost(r) for st in stages for r in st.reqs)
        self.assertAlmostEqual(total, 73.29, places=1)

    def test_cold_open_proposed_is_one_batched_full_fetch(self):
        data = sim.load_data(REPO, 10)
        stages = sim.action_stages("proposed", "cold_open", data)
        self.assertEqual(len(stages), 1)
        self.assertEqual(len(stages[0].reqs), 1)
        self.assertEqual(len(stages[0].reqs[0].points), 10)

    def test_places_batched_in_fifties(self):
        data = sim.load_data(REPO, 10)
        n = len(data["places"])
        stages = sim.action_stages("proposed", "places", data)
        self.assertEqual(len(stages[0].reqs), -(-n // sim.BATCH_SIZE))
        today = sim.action_stages("key-removed-c5", "places", data)
        self.assertEqual((len(today[0].reqs), today[0].concurrency), (n, 5))

    def test_every_persona_action_builds(self):
        data = sim.load_data(REPO, 20)
        for persona in sim.PERSONAS.values():
            for action in list(persona["per_day"]) + list(persona["per_month"]):
                for variant in sim.VARIANTS:
                    self.assertTrue(sim.action_stages(variant, action, data), (variant, action))

    def test_unknown_action_raises(self):
        with self.assertRaises(ValueError):
            sim.action_stages("proposed", "nonsense", sim.load_data(REPO, 1))


class Concurrency(unittest.TestCase):
    class Counting:
        def __init__(self):
            self.lock, self.now, self.peak = threading.Lock(), 0, 0

        def get(self, req):
            with self.lock:
                self.now += 1
                self.peak = max(self.peak, self.now)
            time.sleep(0.02)
            with self.lock:
                self.now -= 1
            return sim.Result(200, 1.0, 0.02)

    def test_stage_respects_its_limit(self):
        reqs = [sim.Req(sim.FORECAST, sim.PARAMS["tile"], [MADISON])] * 12
        for limit in (1, 3):
            t = self.Counting()
            sim.run_stage(t, sim.Stage(reqs, limit))
            self.assertEqual(t.peak, limit)

    def test_stages_of_an_action_run_side_by_side(self):
        reqs = [sim.Req(sim.FORECAST, sim.PARAMS["tile"], [MADISON])] * 4
        t = self.Counting()
        per_stage, _ = sim.run_action(t, [sim.Stage(reqs, 1), sim.Stage(reqs, 1)])
        self.assertEqual(t.peak, 2)
        self.assertEqual([len(s) for s in per_stage], [4, 4])


class Pacing(unittest.TestCase):
    def test_waits_until_the_minute_has_room(self):
        clock = [0.0]
        slept = []

        def sleep(s):
            slept.append(s)
            clock[0] += s

        p = sim.Pacer(100, clock=lambda: clock[0], sleep=sleep)
        p.wait_for(80)
        p.add(80)
        clock[0] = 10
        p.wait_for(30)  # 110 > 100: waits until the first 80 is a minute old
        self.assertEqual(len(slept), 1)
        self.assertGreaterEqual(clock[0], 60)

    def test_an_action_bigger_than_the_budget_still_runs_alone(self):
        p = sim.Pacer(100, clock=lambda: 0.0, sleep=lambda s: self.fail("should not sleep"))
        p.wait_for(500)


class Totals(unittest.TestCase):
    def setUp(self):
        self.records = sim.measure(sim.ModelTransport(), None, REPO, list(sim.VARIANTS), log=lambda *_: None,
                                   sleep=lambda s: None)

    def test_typical_day_adds_up(self):
        p = sim.PERSONAS["typical"]
        expected = sum(self.records[("key-removed", a, 10)].cost * n for a, n in p["per_day"].items())
        self.assertAlmostEqual(sim.persona_totals(self.records, "typical", "key-removed")["day"], expected)

    def test_proposed_never_costs_more_than_today(self):
        for name in sim.PERSONAS:
            today = sim.persona_totals(self.records, name, "key-removed")["month"]
            proposed = sim.persona_totals(self.records, name, "proposed")["month"]
            self.assertLessEqual(proposed, today, name)

    def test_refusals_are_counted(self):
        class Refusing:
            def get(self, req):
                return sim.Result(429, 1.0, 0.0)
        recs = sim.measure(Refusing(), None, REPO, ["proposed", "key-removed"], log=lambda *_: None,
                           sleep=lambda s: None)
        rec = recs[("proposed", "widget", 10)]
        self.assertEqual((rec.refused_first, rec.failed), (1, 1))
        self.assertEqual(rec.rows[0][6], 3)  # tried three times
        today = recs[("key-removed", "widget", 10)]
        self.assertEqual(today.rows[0][6], 1)  # the widget doesn't retry today


    def test_summary_mentions_each_version(self):
        text = sim.summarize(self.records, list(sim.VARIANTS), "Famous Bridges", live=False)
        for v in sim.VARIANTS:
            self.assertIn(f"| {v} |", text)
        self.assertIn("dry run", text)

class AppClientBehaviour(unittest.TestCase):
    class Scripted:
        def __init__(self, statuses):
            self.statuses = list(statuses)

        def get(self, req):
            return sim.Result(self.statuses.pop(0), 1.0, 0.0)

    REQ = sim.Req(sim.FORECAST, sim.PARAMS["tile"], [MADISON])

    def test_retries_a_refusal_with_the_app_waits(self):
        waits = []
        client = sim.AppClient(self.Scripted([429, 429, 200]), None, sleep=waits.append)
        res = client.get(self.REQ, sim.APP_RETRY_WAITS)
        self.assertEqual((res.status, res.attempts, res.first_status), (200, 3, 429))
        self.assertEqual(waits, [0.5, 1.5])

    def test_gives_up_after_the_last_retry(self):
        client = sim.AppClient(self.Scripted([429, 503, 429]), None, sleep=lambda s: None)
        res = client.get(self.REQ, sim.APP_RETRY_WAITS)
        self.assertEqual((res.status, res.attempts), (429, 3))

    def test_does_not_retry_a_client_error(self):
        client = sim.AppClient(self.Scripted([400]), None, sleep=lambda s: self.fail("slept"))
        self.assertEqual(client.get(self.REQ, sim.APP_RETRY_WAITS).attempts, 1)

    def test_no_waits_means_no_retry(self):
        client = sim.AppClient(self.Scripted([429]), None, sleep=lambda s: self.fail("slept"))
        self.assertEqual(client.get(self.REQ, ()).status, 429)

    def test_limit_refusals_are_not_retried(self):
        class OverLimit:
            calls = 0
            def get(self, req):
                OverLimit.calls += 1
                return sim.Result(429, 0.0, 0.0, reason="Hourly API request limit exceeded. Please try again in the next hour.")
        res = sim.AppClient(OverLimit(), None, sleep=lambda s: self.fail("slept")).get(self.REQ, sim.APP_RETRY_WAITS)
        self.assertEqual((res.status, res.attempts, OverLimit.calls), (429, 1, 1))

    def test_reason_is_carried_through(self):
        class Refusing:
            def get(self, req):
                return sim.Result(429, 0.0, 0.0, reason="Too many concurrent requests")
        res = sim.AppClient(Refusing(), None, sleep=lambda s: None).get(self.REQ, sim.APP_RETRY_WAITS)
        self.assertEqual(res.reason, "Too many concurrent requests")

    def test_gate_limits_in_flight_requests(self):
        counting = Concurrency.Counting()
        client = sim.AppClient(counting, 4)
        reqs = [self.REQ] * 20
        sim.run_stage(client, sim.Stage(reqs, 20))
        self.assertEqual(counting.peak, 4)

    def test_each_server_has_its_own_gate(self):
        client = sim.AppClient(self.Scripted([]), 4)
        archive = sim.Req(sim.ARCHIVE, {}, [MADISON])
        self.assertIsNot(client._gate(self.REQ), client._gate(archive))
        self.assertIs(client._gate(self.REQ), client._gate(sim.Req(sim.FORECAST, {}, [MADISON])))
        self.assertIsNone(sim.AppClient(self.Scripted([]), None)._gate(self.REQ))

    def test_jitter_stretches_waits_by_at_most_a_quarter(self):
        waits = []
        client = sim.AppClient(self.Scripted([429, 429, 200]), 4, sleep=waits.append, jitter=True)
        client.get(self.REQ, sim.APP_RETRY_WAITS)
        self.assertTrue(0.5 <= waits[0] <= 0.625 and 1.5 <= waits[1] <= 1.875, waits)

    def test_paths_outside_apidata_retry_only_when_fixed(self):
        data = sim.load_data(REPO, 10)
        for action in ("widget", "around_me", "historical"):
            self.assertEqual(sim.action_stages("key-removed-c5", action, data)[0].retries, (), action)
            self.assertEqual(sim.action_stages("gated", action, data)[0].retries, sim.APP_RETRY_WAITS, action)
        self.assertEqual(sim.action_stages("key-removed", "cold_open", data)[1].retries, sim.APP_RETRY_WAITS)


if __name__ == "__main__":
    unittest.main()
