"""Per-city US weather alerts via the National Weather Service (api.weather.gov).

NWS is US-only. Results are cached 5 minutes and expired alerts are filtered
out. A fetch failure raises (so the UI can show a distinct "couldn't check"
state) and must never be presented as "no alerts". A place NWS doesn't cover
raises NoAlertCoverage, which isn't "no alerts" either.
"""

import requests

from ..cache.memory_cache import TTLCache
from ..places import alert_point
from . import http, nws
from .errors import PlainError

NWS_ALERTS_URL = "https://api.weather.gov/alerts/active"
NWS_ZONES_URL = "https://api.weather.gov/zones"

_cache = TTLCache(default_ttl=300)  # 5 minutes
_out_of_bounds = set()  # points NWS said it doesn't cover, for this run
_land = {}  # point -> whether NWS has a land zone there


class NoAlertCoverage(PlainError):
    """NWS has no alerts for this point, so nothing was checked."""

    logged = False


def _is_out_of_bounds(error):
    """NWS answers 400 "out of bounds" for a point it doesn't cover."""
    resp = error.response
    if resp is None or resp.status_code != 400:
        return False
    try:
        return "out of bounds" in str(resp.json().get("detail", "")).lower()
    except (ValueError, AttributeError):
        return False


def features(data, service="The National Weather Service"):
    """The alert or zone list in a reply. A reply without one is a failed check."""
    if not isinstance(data, dict) or not isinstance(data.get("features"), list):
        raise PlainError(f"{service} sent a reply WeatherFast couldn't read.")
    return data["features"]


def _covers_land(lat, lon):
    """Whether NWS covers the land at a point, not just the sea around it."""
    key = f"{lat},{lon}"
    if key not in _land:
        _land[key] = bool(features(http.get_json(
            NWS_ZONES_URL, params={"type": "land", "point": key})))
    return _land[key]


def _no_coverage():
    return NoAlertCoverage("The National Weather Service doesn't cover this place.")


def check_alerts(lat, lon, named_us):
    """The check to use before saying "no alerts": [] from here means none.

    NWS also answers for its ocean zones, so a Bahamian town, or a bridge pinned
    over the water, gets an empty list that only speaks for the sea. Only a land
    zone at the point makes it "none". Without one, a place ``named_us`` is a
    failed check, and anywhere else has no coverage.
    """
    alerts = fetch_alerts(lat, lon)
    if alerts or _covers_land(*alert_point(lat, lon)):
        return alerts
    if named_us:
        raise PlainError("The National Weather Service answered only for the water here.")
    raise _no_coverage()


def fetch_alerts(lat, lon, use_cache=True):
    """Return the alerts NWS lists for a point, most severe first, for badges.

    An empty list is NOT "no alerts" (see check_alerts). Raises on network/parse
    failure, and NoAlertCoverage where NWS has no coverage. A place pinned over
    water gets the alerts for the water and for the land beside it; if either
    can't be checked, the check failed.
    """
    alerts = _fetch_point(lat, lon, use_cache)
    land = alert_point(lat, lon)
    if land != (lat, lon):
        seen = {a.id for a in alerts}
        alerts = alerts + [a for a in _fetch_point(*land, use_cache) if not a.id or a.id not in seen]
        alerts.sort(key=lambda a: a.sort_key)
    return alerts


def _fetch_point(lat, lon, use_cache):
    key = f"{lat},{lon}"  # exact: a rounded key could answer for the water with the land's alerts
    if use_cache:
        cached = _cache.get(key)
        if cached is not None:
            return cached
        if key in _out_of_bounds:
            raise _no_coverage()

    try:
        data = http.get_json(NWS_ALERTS_URL, params={"point": f"{lat},{lon}"})
    except requests.HTTPError as e:
        if _is_out_of_bounds(e):
            _out_of_bounds.add(key)
            raise _no_coverage() from e
        raise
    alerts = [nws.parse_feature(f) for f in features(data)]
    alerts = [a for a in alerts if not a.is_expired()]
    alerts.sort(key=lambda a: a.sort_key)
    _cache.set(key, alerts)
    return alerts
