"""Per-city US weather alerts via the National Weather Service (api.weather.gov).

NWS is US-only. Results are cached 5 minutes and expired alerts are filtered
out. A fetch failure raises (so the UI can show a distinct "couldn't check"
state) and must never be presented as "no alerts". A place NWS doesn't cover
raises NoAlertCoverage, which isn't "no alerts" either.
"""

import requests

from ..cache.memory_cache import TTLCache
from . import http, nws

NWS_ALERTS_URL = "https://api.weather.gov/alerts/active"
NWS_ZONES_URL = "https://api.weather.gov/zones"

_cache = TTLCache(default_ttl=300)  # 5 minutes
_not_covered = set()  # points NWS said it doesn't cover, for this run


class NoAlertCoverage(Exception):
    """NWS has no alerts for this point, so nothing was checked."""


def _is_out_of_bounds(error):
    """NWS answers 400 "out of bounds" for a point it doesn't cover."""
    resp = error.response
    if resp is None or resp.status_code != 400:
        return False
    try:
        return "out of bounds" in str(resp.json().get("detail", "")).lower()
    except (ValueError, AttributeError):
        return False


def _features(data):
    if not isinstance(data, dict) or not isinstance(data.get("features"), list):
        raise ValueError("The National Weather Service sent a reply with no list in it.")
    return data["features"]


def _covers_land(lat, lon):
    """Whether NWS covers the land at a point, not just the sea around it."""
    return bool(_features(http.get_json(
        NWS_ZONES_URL, params={"type": "land", "point": f"{lat},{lon}"})))


def _no_coverage(key):
    _not_covered.add(key)
    return NoAlertCoverage("The National Weather Service doesn't cover this place.")


def fetch_alerts(lat, lon, use_cache=True, known_us=False):
    """Return a severity-sorted list of active WeatherAlert for a US coordinate.

    Raises on network/parse failure so callers can distinguish "couldn't check"
    from "no active alerts", and NoAlertCoverage where NWS has no coverage.

    NWS also answers for its ocean zones, so a Bahamian town gets an empty list
    that only speaks for the sea. Unless ``known_us``, an empty answer counts as
    "no alerts" only where NWS has a land zone.
    """
    key = f"{lat:.3f},{lon:.3f}"
    if use_cache:
        cached = _cache.get(key)
        if cached is not None:
            return cached
        if key in _not_covered:
            raise _no_coverage(key)

    try:
        data = http.get_json(NWS_ALERTS_URL, params={"point": f"{lat},{lon}"})
    except requests.HTTPError as e:
        if _is_out_of_bounds(e):
            raise _no_coverage(key) from e
        raise
    alerts = [nws.parse_feature(f) for f in _features(data)]
    alerts = [a for a in alerts if not a.is_expired()]
    if not alerts and not known_us and not _covers_land(lat, lon):
        raise _no_coverage(key)
    alerts.sort(key=lambda a: a.sort_key)
    _cache.set(key, alerts)
    return alerts
