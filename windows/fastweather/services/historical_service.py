"""Historical weather via the Open-Meteo archive API (+ forecast past_days).

The archive lags real time by a few days; for very recent dates the forecast
API's past_days provides the same daily fields with no lag. Results are disk-
cached (historical data never changes). Multi-year lookups fetch each year
concurrently.
"""

import calendar
from concurrent.futures import ThreadPoolExecutor
from datetime import date, timedelta

from ..cache.disk_cache import DiskCache
from ..constants import OPEN_METEO_API_URL, OPEN_METEO_ARCHIVE_URL
from ..models.historical import HistoricalDay
from . import http
from .errors import plain

_DAILY = "weathercode,temperature_2m_max,temperature_2m_min,precipitation_sum,snowfall_sum,windspeed_10m_max"

_cache = None


def _disk():
    global _cache
    if _cache is None:
        _cache = DiskCache("historical", max_age=None)  # permanent
    return _cache


def _day_from(daily, idx):
    def g(key):
        arr = daily.get(key)
        return arr[idx] if arr and idx < len(arr) else None
    return HistoricalDay(
        date=daily.get("time", [None])[idx] if idx < len(daily.get("time", [])) else None,
        temp_max=g("temperature_2m_max"),
        temp_min=g("temperature_2m_min"),
        precip_sum=g("precipitation_sum"),
        snowfall_sum=g("snowfall_sum"),
        wind_max=g("windspeed_10m_max"),
        weather_code=g("weathercode"),
    )


def _is_recent(end_date):
    """Ranges ending in the last ten days come from the forecast API and can
    still change, so they are neither cached nor read from the cache."""
    return date.fromisoformat(end_date) >= date.today() - timedelta(days=10)


def _fetch_range_raw(lat, lon, start_date, end_date):
    """Fetch a date range, choosing archive vs forecast-past_days by recency."""
    today = date.today()

    if _is_recent(end_date):
        # Use forecast past_days for recency (archive lags a few days).
        past_days = min(92, (today - date.fromisoformat(start_date)).days + 1)
        data = http.get_json(OPEN_METEO_API_URL, params={
            "latitude": lat, "longitude": lon, "timezone": "auto",
            # Two forecast days so a city behind this computer's time zone still
            # returns this computer's today (timezone=auto uses the city's dates).
            "daily": _DAILY, "past_days": max(1, past_days), "forecast_days": 2,
        })
    else:
        data = http.get_json(OPEN_METEO_ARCHIVE_URL, params={
            "latitude": lat, "longitude": lon, "timezone": "auto",
            "daily": _DAILY, "start_date": start_date, "end_date": end_date,
        })
    return data.get("daily", {})


def fetch_range(lat, lon, start_date, end_date):
    """Return HistoricalDay list for [start_date, end_date] inclusive."""
    key = f"range:{lat:.3f},{lon:.3f}:{start_date}:{end_date}"
    recent = _is_recent(end_date)
    # An empty cached list is a failed lookup, not data; fetch it again.
    cached = None if recent else _disk().get(key)
    if cached:
        return [HistoricalDay(**d) for d in cached]

    daily = _fetch_range_raw(lat, lon, start_date, end_date)
    times = daily.get("time", [])
    days = []
    for i, t in enumerate(times):
        if start_date <= t <= end_date:
            days.append(_day_from(daily, i))
    if days and not recent:
        _disk().set(key, [d.__dict__ for d in days])
    return days


def fetch_single_day(lat, lon, day_iso):
    days = fetch_range(lat, lon, day_iso, day_iso)
    return days[0] if days else HistoricalDay(date=day_iso, error="No data")


def fetch_multi_year(lat, lon, month, day, years_back, end_year=None):
    """Same calendar day across `years_back` years ending at `end_year`
    (default last year), newest first. Years before the 1940 archive start
    are left out."""
    if end_year is None:
        end_year = date.today().year - 1
    years = [y for y in range(end_year, end_year - years_back, -1) if y >= 1940]

    def one(year):
        # Feb 29 falls back to Feb 28 in non-leap years, as the year jumps do.
        day_in_year = 28 if (month, day) == (2, 29) and not calendar.isleap(year) else day
        iso = f"{year:04d}-{month:02d}-{day_in_year:02d}"
        try:
            return fetch_single_day(lat, lon, iso)
        except Exception as e:  # noqa: BLE001
            return HistoricalDay(date=iso, error=plain(e))

    with ThreadPoolExecutor(max_workers=5) as ex:
        return list(ex.map(one, years))
