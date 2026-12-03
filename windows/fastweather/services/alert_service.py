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

_cache = TTLCache(default_ttl=300)  # 5 minutes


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


def fetch_alerts(lat, lon, use_cache=True):
    """Return a severity-sorted list of active WeatherAlert for a US coordinate.

    Raises on network/parse failure so callers can distinguish "couldn't check"
    from "no active alerts", and NoAlertCoverage where NWS has no coverage.
    """
    key = f"{lat:.3f},{lon:.3f}"
    if use_cache:
        cached = _cache.get(key)
        if cached is not None:
            return cached

    try:
        data = http.get_json(NWS_ALERTS_URL, params={"point": f"{lat},{lon}"})
    except requests.HTTPError as e:
        if _is_out_of_bounds(e):
            raise NoAlertCoverage("The National Weather Service doesn't cover this place.") from e
        raise
    if not isinstance(data, dict) or not isinstance(data.get("features"), list):
        raise ValueError("The National Weather Service sent a reply with no alert list.")
    alerts = [nws.parse_feature(f) for f in data["features"]]
    alerts = [a for a in alerts if not a.is_expired()]
    alerts.sort(key=lambda a: a.sort_key)
    _cache.set(key, alerts)
    return alerts
