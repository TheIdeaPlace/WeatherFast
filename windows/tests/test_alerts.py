import unittest
from datetime import datetime, timedelta, timezone

import requests

from fastweather.models import alert as A
from fastweather.places import is_named_us, load_categories
from fastweather.services import alert_browser_service, alert_service, nws
from fastweather.services.errors import PlainError
from fastweather.ui import alert_format as F


def _future(hours=6):
    return (datetime.now(timezone.utc) + timedelta(hours=hours)).isoformat()


def _past(hours=6):
    return (datetime.now(timezone.utc) - timedelta(hours=hours)).isoformat()


class HazardTests(unittest.TestCase):
    def test_classification_order(self):
        cases = {
            "Tornado Warning": "Storms",
            "Hurricane Warning": "Tropical",
            "Winter Storm Warning": "Winter",   # winter before storms/heat
            "Excessive Heat Warning": "Heat",
            "Air Quality Alert": "Air Quality",
            "Flood Warning": "Flooding",
            "High Wind Warning": "Wind",
            "Small Craft Advisory": "Marine & Coastal",
            "Dense Fog Advisory": "Fog",
            "Rip Current Statement": "Marine & Coastal",
        }
        for event, expected in cases.items():
            self.assertEqual(A.classify_hazard(event), expected, event)


class SeverityFilterTests(unittest.TestCase):
    def test_exclusive(self):
        self.assertTrue(A.severity_filter_includes("All", "Minor"))
        self.assertTrue(A.severity_filter_includes("Severe", "Severe"))
        self.assertFalse(A.severity_filter_includes("Severe", "Extreme"))
        self.assertFalse(A.severity_filter_includes("Moderate", "Severe"))


class DigestTests(unittest.TestCase):
    def _mk(self, event, sev, area):
        return A.WeatherAlert(event, sev, "", "", "", "", _future(), area)

    def test_group_and_sort(self):
        alerts = [
            self._mk("Flood Warning", "Severe", "A"),
            self._mk("Flood Warning", "Severe", "B"),
            self._mk("Tornado Warning", "Extreme", "C"),
        ]
        groups = A.build_digest(alerts, "All", None)
        # Extreme first despite fewer areas
        self.assertEqual(groups[0].event, "Tornado Warning")
        self.assertEqual(groups[0].count, 1)
        self.assertEqual(groups[1].event, "Flood Warning")
        self.assertEqual(groups[1].count, 2)

    def test_severity_filter(self):
        alerts = [self._mk("Flood Warning", "Severe", "A"),
                  self._mk("Heat Advisory", "Minor", "B")]
        groups = A.build_digest(alerts, "Severe", None)
        self.assertEqual(len(groups), 1)
        self.assertEqual(groups[0].severity, "Severe")

    def test_hazard_filter(self):
        alerts = [self._mk("Flood Warning", "Severe", "A"),
                  self._mk("High Wind Warning", "Severe", "B")]
        groups = A.build_digest(alerts, "All", "Flooding")
        self.assertEqual(len(groups), 1)
        self.assertEqual(groups[0].event, "Flood Warning")


class ExpiryTests(unittest.TestCase):
    def test_expired(self):
        a = A.WeatherAlert("X", "Severe", "", "", "", "", _past(), "")
        self.assertTrue(a.is_expired())

    def test_active(self):
        a = A.WeatherAlert("X", "Severe", "", "", "", "", _future(), "")
        self.assertFalse(a.is_expired())

    def test_no_end_kept(self):
        a = A.WeatherAlert("X", "Severe", "", "", "", "", "", "")
        self.assertFalse(a.is_expired())


class NWSParseTests(unittest.TestCase):
    def test_parse_and_area_labeling(self):
        feature = {"properties": {
            "id": "x1", "event": "Flood Warning", "severity": "Severe",
            "areaDesc": "Dane", "onset": _past(1), "ends": _future(),
            "geocode": {"UGC": ["WIC025", "WIC021"]},
        }}
        a = nws.parse_feature(feature)
        self.assertEqual(a.severity, "Severe")
        self.assertEqual(a.area, "Dane, WI")
        self.assertEqual(a.source, "NWS")

    def test_air_quality_severity_promotion(self):
        feature = {"properties": {"event": "Air Quality Alert", "severity": "Unknown",
                                  "areaDesc": "Zone", "ends": _future()}}
        self.assertEqual(nws.parse_feature(feature).severity, "Moderate")

    def test_ends_clamped_to_onset(self):
        feature = {"properties": {"event": "X", "onset": _future(5), "ends": _future(1),
                                  "areaDesc": "Z"}}
        a = nws.parse_feature(feature)
        self.assertEqual(a.ends, a.onset)  # ends before onset -> clamped


class AlertServiceTests(unittest.TestCase):
    def setUp(self):
        self._orig = alert_service.http.get_json
        alert_service._out_of_bounds.clear()
        alert_service._land.clear()
        alert_service._cache.clear()

    def tearDown(self):
        alert_service.http.get_json = self._orig

    def test_filters_expired_and_sorts(self):
        alert_service.http.get_json = lambda *a, **k: {"features": [
            {"properties": {"event": "Old", "severity": "Extreme", "areaDesc": "A",
                            "ends": _past()}},
            {"properties": {"event": "Minor Now", "severity": "Minor", "areaDesc": "B",
                            "ends": _future()}},
            {"properties": {"event": "Severe Now", "severity": "Severe", "areaDesc": "C",
                            "ends": _future()}},
        ]}
        alerts = alert_service.fetch_alerts(9.0, 9.0, use_cache=False)
        self.assertEqual([a.event for a in alerts], ["Severe Now", "Minor Now"])

    def test_failure_raises(self):
        # Callers must be able to tell "couldn't check" from "no alerts".
        def boom(*a, **k):
            raise RuntimeError("down")
        alert_service.http.get_json = boom
        with self.assertRaises(RuntimeError):
            alert_service.fetch_alerts(9.0, 9.0, use_cache=False)


    def _http_error(self, status, body):
        resp = requests.Response()
        resp.status_code = status
        resp._content = body

        def fail(*a, **k):
            raise requests.HTTPError("refused", response=resp)
        alert_service.http.get_json = fail

    def test_out_of_bounds_is_no_coverage(self):
        self._http_error(400, b'{"detail": "Parameter \\"point\\" is invalid: out of bounds"}')
        with self.assertRaises(alert_service.NoAlertCoverage):
            alert_service.fetch_alerts(51.5, -0.12, use_cache=False)

    def test_other_http_errors_are_failed_checks(self):
        for status, body in ((400, b'{"detail": "bad request"}'), (400, b"<html>"),
                             (400, b"[]"), (503, b"")):
            with self.subTest(status=status, body=body):
                self._http_error(status, body)
                with self.assertRaises(requests.HTTPError):
                    alert_service.fetch_alerts(43.0, -89.0, use_cache=False)

    def test_reply_without_an_alert_list_is_a_failed_check(self):
        for reply in ({}, [], None, {"features": None}):
            with self.subTest(reply=reply):
                alert_service.http.get_json = lambda *a, **k: reply
                with self.assertRaises(PlainError):
                    alert_service.fetch_alerts(43.0, -89.0, use_cache=False)

    def test_a_place_pinned_over_water_is_asked_about_on_land(self):
        bridge = next(p for c in load_categories() for p in c["places"] if p["name"] == "Brooklyn Bridge")
        self._answers([{}])
        self.assertEqual(alert_service.check_alerts(bridge["lat"], bridge["lon"], True), [])
        pin, land = (f"{bridge['lat']},{bridge['lon']}", f"{bridge['alertLat']},{bridge['alertLon']}")
        self.assertEqual(self.points, [pin, land, land])  # alerts at both, then the land zone

    def test_a_point_beside_a_land_point_is_asked_about_itself(self):
        pipeline = next(p for c in load_categories() for p in c["places"] if p["name"] == "Banzai Pipeline")
        self._answers([{}])
        near = (round(pipeline["alertLat"] - 0.0002, 4), round(pipeline["alertLon"] - 0.0003, 4))
        alert_service.check_alerts(*near, True)
        self.assertIn(f"{near[0]},{near[1]}", self.points)
        self.assertIn(f"{pipeline['alertLat']},{pipeline['alertLon']}", self.points)

    def test_alerts_over_the_water_and_on_land_are_both_shown_once(self):
        bridge = next(p for c in load_categories() for p in c["places"] if p["name"] == "Brooklyn Bridge")
        pin, land = (f"{bridge['lat']},{bridge['lon']}", f"{bridge['alertLat']},{bridge['alertLon']}")

        def alert(name, severity):
            return {"properties": {"id": name, "event": name, "severity": severity, "areaDesc": "A",
                                   "ends": _future()}}
        both = alert("Coastal Flood Warning", "Severe")
        at = {pin: [alert("Small Craft Advisory", "Minor"), both], land: [both, alert("Tornado Warning", "Extreme")]}

        def get(url, params=None, **k):
            if at.get(params["point"]) is None:
                raise OSError("down")
            return {"features": at[params["point"]]}
        alert_service.http.get_json = get
        alerts = alert_service.check_alerts(bridge["lat"], bridge["lon"], True)
        self.assertEqual([a.event for a in alerts],
                         ["Tornado Warning", "Coastal Flood Warning", "Small Craft Advisory"])
        for down in (pin, land):
            with self.subTest(down=down):
                alert_service._cache.clear()
                saved, at[down] = at[down], None
                with self.assertRaises(OSError):
                    alert_service.check_alerts(bridge["lat"], bridge["lon"], True)
                at[down] = saved

    def _answers(self, zones, alerts=()):
        self.asked, self.points = [], []

        def get(url, params=None, **k):
            self.asked.append(url)
            self.points.append((params or {}).get("point"))
            if url == alert_service.NWS_ZONES_URL:
                if isinstance(zones, Exception):
                    raise zones
                return {"features": zones}
            return {"features": list(alerts)}
        alert_service.http.get_json = get

    def test_none_needs_a_land_zone(self):
        self._answers([{}])
        self.assertEqual(alert_service.check_alerts(43.0, -89.0, True), [])
        self.assertEqual(alert_service.check_alerts(43.0, -89.0, False), [])
        self.assertEqual(self.asked.count(alert_service.NWS_ZONES_URL), 1)  # remembered

    def test_sea_only_abroad_is_no_coverage_and_in_the_us_a_failed_check(self):
        self._answers([])
        with self.assertRaises(alert_service.NoAlertCoverage):
            alert_service.check_alerts(26.5, -77.0, False)
        with self.assertRaises(RuntimeError):
            alert_service.check_alerts(43.0, -89.0, True)

    def test_sea_only_place_still_gets_alerts_issued_later(self):
        self._answers([])
        with self.assertRaises(alert_service.NoAlertCoverage):
            alert_service.check_alerts(26.5, -77.0, False)
        alert_service._cache.clear()
        self._answers([], [{"properties": {"event": "Gale Warning", "severity": "Severe",
                                           "areaDesc": "A", "ends": _future()}}])
        alerts = alert_service.check_alerts(26.5, -77.0, False)
        self.assertEqual([a.event for a in alerts], ["Gale Warning"])

    def test_failed_land_check_is_a_failed_check(self):
        self._answers(OSError("down"))
        with self.assertRaises(OSError):
            alert_service.check_alerts(26.5, -77.0, False)

    def test_badges_ask_only_for_alerts(self):
        self._answers([])
        self.assertEqual(alert_service.fetch_alerts(43.0, -89.0), [])
        self.assertEqual(self.asked, [alert_service.NWS_ALERTS_URL])

    def test_browser_reply_without_an_alert_list_is_a_failed_check(self):
        for region, service in (("us", "National Weather Service"), ("ca", "Environment Canada")):
            for reply in ({}, {"features": None}, []):
                with self.subTest(region=region, reply=reply):
                    alert_service.http.get_json = lambda *a, **k: reply
                    with self.assertRaisesRegex(PlainError, service):
                        alert_browser_service.fetch_region_alerts(region, use_cache=False)

    def test_named_us_includes_saved_us_places(self):
        self.assertTrue(is_named_us("Madison, Wisconsin, United States"))
        self.assertTrue(is_named_us("Golden Gate Bridge, San Francisco"))
        self.assertFalse(is_named_us("Millau Viaduct, Millau"))
        self.assertFalse(is_named_us("Marsh Harbour, Bahamas"))

    def test_no_coverage_never_reads_as_no_alerts(self):
        self.assertEqual(
            F.no_coverage_text("London"),
            "WeatherFast has no alert service for London. "
            "This does not mean there are no alerts.")

    def test_no_coverage_in_canada_points_to_the_browser(self):
        pointer = "Browse Weather Alerts covers Canada."
        self.assertTrue(F.no_coverage_text("Toronto, Ontario, Canada").endswith(pointer))
        for name in ("Lions Gate Bridge, Vancouver", "Hudson Bay - Canada"):
            self.assertTrue(F.no_coverage_text(name).endswith(pointer), name)
        for name in ("London, England, United Kingdom", "Canada, Kentucky, United States",
                     "Golden Gate Bridge, San Francisco", "Little Canada, Minnesota, United States"):
            self.assertNotIn(pointer, F.no_coverage_text(name))


class CityRowBadgeTests(unittest.TestCase):
    def _mk(self, event, sev):
        return A.WeatherAlert(event, sev, "", "", "", "", _future(), "Area")

    def test_no_alerts_no_badge(self):
        self.assertEqual(F.city_row_badge([]), "")

    def test_names_worst_alert(self):
        badge = F.city_row_badge([self._mk("Frost Advisory", "Minor"),
                                  self._mk("Tornado Warning", "Extreme")])
        self.assertIn("EXTREME", badge)
        self.assertIn("Tornado Warning", badge)

    def test_counts_the_rest(self):
        alerts = [self._mk("Tornado Warning", "Extreme"),
                  self._mk("Flood Warning", "Severe"),
                  self._mk("Frost Advisory", "Minor")]
        self.assertIn("+2 more", F.city_row_badge(alerts))
        self.assertNotIn("more", F.city_row_badge(alerts[:1]))


class UnwrapTests(unittest.TestCase):
    # NWS hard-wraps at ~68 columns, mid-sentence.
    NWS = ("* WHAT...Heat index values of 100 to 103 degrees expected.\n\n"
           "* IMPACTS...Hot temperatures and high humidity may cause heat\n"
           "illnesses.\n\n"
           "* ADDITIONAL DETAILS...Areas along the immediate Lake Michigan\n"
           "shoreline may see some relief.\n&&")

    def test_sentence_is_not_split(self):
        paras = F.unwrap(self.NWS)
        self.assertIn("* IMPACTS...Hot temperatures and high humidity may cause "
                      "heat illnesses.", paras)
        # No row is a stranded fragment of the previous sentence.
        self.assertNotIn("illnesses.", paras)

    def test_one_paragraph_per_bullet(self):
        self.assertEqual(len(F.unwrap(self.NWS)), 3)

    def test_bullets_split_without_blank_lines(self):
        paras = F.unwrap("* WHAT...Rain.\n* WHERE...Dane.")
        self.assertEqual(paras, ["* WHAT...Rain.", "* WHERE...Dane."])

    def test_product_delimiters_dropped(self):
        self.assertNotIn("&&", F.unwrap(self.NWS))
        self.assertNotIn("$$", F.unwrap("Stay hydrated.\n$$"))

    def test_empty(self):
        self.assertEqual(F.unwrap(""), [])
        self.assertEqual(F.unwrap(None), [])


class SectionLinesTests(unittest.TestCase):
    def _mk(self, event, sev):
        return A.WeatherAlert(event, sev, "", "", "", "", _future(), "Area")

    def test_off_is_omitted_entirely(self):
        self.assertEqual(F.section_lines("off"), ([], {}))

    def test_error_is_never_no_alerts(self):
        lines, actions = F.section_lines("error", [], "down", "Madison")
        text = " ".join(lines)
        self.assertIn("Couldn't check alerts for Madison. This does not mean there are no alerts.", lines)
        self.assertIn("Reason: down", lines)
        self.assertNotIn("No active alerts", text)
        self.assertIn(F.RETRY, actions.values())

    def test_empty_says_no_alerts(self):
        lines, actions = F.section_lines("ok", [])
        self.assertIn("No active alerts.", lines)
        self.assertEqual(actions, {})

    def test_alert_rows_are_actionable(self):
        alerts = [self._mk("Tornado Warning", "Extreme"), self._mk("Flood Warning", "Severe")]
        lines, actions = F.section_lines("ok", alerts)
        # Header then the alerts themselves - no count/instruction preamble.
        self.assertEqual(lines[0], "ALERTS")
        self.assertTrue(lines[1].startswith("EXTREME: Tornado Warning"))
        # Every mapped index points at that alert's own row.
        self.assertEqual(len(actions), 2)
        for idx, alert in actions.items():
            self.assertIn(alert.event, lines[idx])


if __name__ == "__main__":
    unittest.main()
