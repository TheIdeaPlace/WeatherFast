"""Detailed forecasts: the National Weather Service's for a U.S. place, and
Environment Canada's for a Canadian one. Free, no key.

The National Weather Service takes two requests: /points/<lat>,<lon> says which
forecast area a place is in (kept for a day), and that area's forecast has the
text (kept as long as the reply says it's good for, an hour at most).

Environment Canada's City Page Weather service has text for each of about 840
places, so a city gets the nearest place's, named. Its replies:
- are metric only, and write "minus 6" in words;
- name a period by weekday ("Thursday night") with no times, so its end is
  worked out here;
- include places that stopped being updated weeks ago and still say "Tonight",
  so old text is passed over, however near the place is.
The service is marked experimental, so a change in its replies has to read as a
failed load, never as "none here".
"""

import math
import re
import time
from datetime import datetime, timedelta, timezone
from urllib.parse import urlsplit

import requests

from ..cache.memory_cache import TTLCache
from ..constants import DEFAULT_TIMEOUT
from ..geo import haversine_km
from ..models.detailed_forecast import Period, DetailedForecast
from ..places import alert_point, is_named_canada, is_named_us
from . import http
from .errors import PlainError

NWS_POINTS_URL = "https://api.weather.gov/points/"
CANADA_URL = "https://api.weather.gc.ca/collections/citypageweather-realtime/items"

# Its licence asks for this wording, spelled this way, wherever its words are shown.
CANADA_CREDIT = ("Contains information licenced under the Data Server End-use Licence of "
                 "Environment and Climate Change Canada.")

# How far to look for a Canadian place, in kilometers: close by first, because
# near a big city the wider search brings dozens of forecasts.
CANADA_SEARCHES = (25, 100)
# The service issues new text several times a day. Older than this, it has stopped.
CANADA_OLDEST = timedelta(hours=24)
CANADA_LIFETIME = 15 * 60

# Only the parts used here: whole entries are ten times the size.
_CANADA_PROPERTIES = ",".join((
    "identifier", "name.en", "forecastGroup.timestamp.en",
    "forecastGroup.forecasts.period.textForecastName.en",
    "forecastGroup.forecasts.period.value.en",
    "forecastGroup.forecasts.textSummary.en",
    "forecastGroup.forecasts.temperatures.textSummary.en",
    "forecastGroup.forecasts.windChill.textSummary.en",
))

_US_STATES = frozenset((
    "Alabama", "Alaska", "Arizona", "Arkansas", "California", "Colorado", "Connecticut",
    "Delaware", "District of Columbia", "Florida", "Georgia", "Hawaii", "Idaho", "Illinois",
    "Indiana", "Iowa", "Kansas", "Kentucky", "Louisiana", "Maine", "Maryland", "Massachusetts",
    "Michigan", "Minnesota", "Mississippi", "Missouri", "Montana", "Nebraska", "Nevada",
    "New Hampshire", "New Jersey", "New Mexico", "New York", "North Carolina", "North Dakota",
    "Ohio", "Oklahoma", "Oregon", "Pennsylvania", "Rhode Island", "South Carolina",
    "South Dakota", "Tennessee", "Texas", "Utah", "Vermont", "Virginia", "Washington",
    "West Virginia", "Wisconsin", "Wyoming",
))
# The service writes for these too, but not for American Samoa, and its server
# fails for Palau, Micronesia and the Marshall Islands.
_US_TERRITORIES = frozenset(("Puerto Rico", "U.S. Virgin Islands", "Guam",
                             "Northern Mariana Islands"))
_PROVINCES = frozenset((
    "Alberta", "British Columbia", "Manitoba", "New Brunswick", "Newfoundland and Labrador",
    "Northwest Territories", "Nova Scotia", "Nunavut", "Ontario", "Prince Edward Island",
    "Quebec", "Québec", "Saskatchewan", "Yukon",
))

RETRY_DELAY = 1.0

_areas = TTLCache(default_ttl=24 * 60 * 60)  # point -> its forecast's address
_forecasts = TTLCache()


class NotCovered(PlainError):
    """The service has no detailed forecast for this place, such as open water."""

    logged = False


def source_for(name, lon):
    """Which service writes for a city: "us", "canada", or None.

    A saved city is only a name and coordinates. The name usually ends with the
    country, but Add My Location can save just "Madison, Wisconsin" (and "Tbilisi,
    Georgia" isn't in the U.S., so a bare state counts only in the west).
    """
    last = name.rsplit(",", 1)[-1].rsplit(" - ", 1)[-1].strip()
    if is_named_canada(name) or last in _PROVINCES:
        return "canada"
    if "American Samoa" in name:
        return None
    if is_named_us(name) or last in _US_TERRITORIES or (last in _US_STATES and lon < -60):
        return "us"
    return None


def not_covered_text(name, source):
    if source == "canada":
        return f"Environment Canada has no current detailed forecast near {name}."
    return f"The National Weather Service has no detailed forecast for {name}."


def fetch(source, lat, lon, unit, utc_offset_seconds=0):
    """The forecast for a place, in ``unit`` ("F" or "C") where there's a choice.

    ``utc_offset_seconds`` is the place's own, to tell when "Thursday night" is
    over in Canada. Raises NotCovered when the service has none here, and
    anything else when the load failed.
    """
    if source == "canada":
        return _fetch_canada(lat, lon, utc_offset_seconds)
    return _fetch_us(lat, lon, unit)


def clear_cache():
    _areas.clear()
    _forecasts.clear()


def _get(url, params=None):
    """One request, tried once more after a server error, which the National
    Weather Service often gets over in a moment. A 404 is NotCovered."""
    for attempt in (0, 1):
        resp = http.session().get(url, params=params, timeout=DEFAULT_TIMEOUT)
        if resp.status_code < 500 or attempt:
            break
        time.sleep(RETRY_DELAY)
    if resp.status_code == 404:
        raise NotCovered("There's no detailed forecast for this place.")
    resp.raise_for_status()
    return resp


def _json(resp):
    try:
        return resp.json()
    except requests.JSONDecodeError as e:
        e.response = resp  # so the message can name the service
        raise


def _dict(value):
    return value if isinstance(value, dict) else {}


def _time(text):
    """An ISO time with its offset, or None."""
    try:
        when = datetime.fromisoformat(text)
    except (TypeError, ValueError):
        return None
    return when if when.tzinfo else None


# -- National Weather Service ------------------------------------------------

def _unreadable_us():
    return PlainError("The National Weather Service sent a reply WeatherFast couldn't read.")


def us_point(lat, lon):
    """The point to ask about: land beside a bridge or beach pinned over water,
    in four decimals at most and with no trailing zeros, or it redirects."""
    return ",".join(f"{v:.4f}".rstrip("0").rstrip(".") for v in alert_point(lat, lon))


def lifetime(headers):
    """Seconds a reply says it's good for: at most an hour, and a few minutes if
    it doesn't say."""
    m = re.search(r"(?:^|[\s,])max-age=(\d+)", headers.get("Cache-Control") or "")
    return min(int(m.group(1)), 3600) if m else 300


def _fetch_us(lat, lon, unit):
    point = us_point(lat, lon)
    area = _areas.get(point)
    if area:
        try:
            return _us_text(area, unit)
        except NotCovered:
            pass  # a remembered area that's gone has been redrawn: look it up again
    area = _us_area(point)
    _areas.set(point, area)
    return _us_text(area, unit)


def _us_area(point):
    props = _dict(_json(_get(NWS_POINTS_URL + point))).get("properties")
    if not isinstance(props, dict):
        raise _unreadable_us()
    address = props.get("forecast")
    if not address:  # American Samoa has an entry with no forecast in it
        raise NotCovered("There's no detailed forecast for this place.")
    parts = urlsplit(str(address))
    if parts.scheme != "https" or parts.hostname != "api.weather.gov":
        raise _unreadable_us()
    return address


def _us_text(area, unit):
    kept = _forecasts.get((area, unit))
    if kept:
        return kept
    resp = _get(area, params={"units": "us" if unit == "F" else "si"})
    forecast = parse_us(_json(resp))
    _forecasts.set((area, unit), forecast, ttl=lifetime(resp.headers))
    return forecast


def parse_us(data):
    props = _dict(_dict(data).get("properties"))
    # The reply's own word, never the units asked for: a mislabeled 46 is a wrong forecast.
    unit = {"us": "F", "si": "C"}.get(props.get("units"))
    periods = []
    for p in props.get("periods") or []:
        p = _dict(p)
        text = str(p.get("detailedForecast") or "").strip()
        if text and p.get("name"):
            periods.append(Period(name=p["name"], text=text, end=_time(p.get("endTime"))))
    if unit is None or not periods:
        raise _unreadable_us()
    return DetailedForecast(periods=tuple(periods), updated=_time(props.get("updateTime")), unit=unit)


# -- Environment Canada ------------------------------------------------------

def _unreadable_canada():
    return PlainError("Environment Canada sent a reply WeatherFast couldn't read.")


def _fetch_canada(lat, lon, utc_offset_seconds):
    key = (lat, lon, utc_offset_seconds)
    kept = _forecasts.get(key)
    if kept:
        return kept
    for reach in CANADA_SEARCHES:
        try:
            resp = _get(CANADA_URL, params=canada_params(lat, lon, reach))
        except NotCovered as e:
            # An empty list is its answer for "none here", so a 404 means the service has moved.
            raise PlainError("Environment Canada's detailed forecasts aren't where "
                             "WeatherFast looks for them.") from e
        forecast = nearest_canadian(_json(resp), lat, lon, reach, utc_offset_seconds)
        if forecast:
            _forecasts.set(key, forecast, ttl=CANADA_LIFETIME)
            return forecast
    raise NotCovered("There's no current detailed forecast near this place.")


def canada_params(lat, lon, reach):
    """The places in a box that holds everything within ``reach`` km of a point."""
    tall = reach / 111
    # A degree of longitude narrows toward the pole. The northernmost place is at 82.5.
    wide = tall / max(math.cos(math.radians(abs(lat) + tall)), 0.05)
    box = (max(lon - wide, -180), max(lat - tall, -90), min(lon + wide, 180), min(lat + tall, 90))
    return {"f": "json", "limit": 500, "bbox": ",".join(f"{v:.3f}" for v in box),
            "properties": _CANADA_PROPERTIES}


def _en(value):
    text = _dict(value).get("en")
    return text if isinstance(text, str) else None


def _summary(value):
    return _en(_dict(value).get("textSummary"))


def nearest_canadian(data, lat, lon, reach, utc_offset_seconds=0, now=None):
    """The nearest place's forecast that is still being updated, or None if none
    is within ``reach`` km."""
    now = now or datetime.now(timezone.utc)
    features = _dict(data).get("features")
    if not isinstance(features, list):
        raise _unreadable_canada()

    places, has_text, is_readable = [], False, False
    for feature in features:
        entry = _dict(_dict(feature).get("properties"))
        group = _dict(entry.get("forecastGroup"))
        forecasts = group.get("forecasts")
        forecasts = [_dict(f) for f in forecasts] if isinstance(forecasts, list) else []
        name, issued = _en(entry.get("name")), _time(_en(group.get("timestamp")))
        if any(_summary(f) for f in forecasts):
            has_text = True
            is_readable = is_readable or bool(name and issued)
        at = _dict(_dict(feature).get("geometry")).get("coordinates")
        try:
            kilometers = haversine_km(lat, lon, float(at[1]), float(at[0]))
        except (TypeError, ValueError, IndexError):
            continue
        if name and issued and kilometers <= reach and now - issued < CANADA_OLDEST:
            places.append((kilometers, name, issued, forecasts))
    # A few places have an entry and no forecast. But when none of several has any
    # text, or none with text can be named and dated, the replies have changed.
    if not (is_readable if has_text else len(features) < 2):
        raise _unreadable_canada()

    zone = timezone(timedelta(seconds=utc_offset_seconds))
    for kilometers, name, issued, forecasts in sorted(places, key=lambda p: p[0]):
        forecast = DetailedForecast(periods=_canadian_periods(forecasts, issued, zone),
                                   updated=issued, unit="C", place=name, kilometers=kilometers)
        if forecast.current_periods(now):
            return forecast
    return None


def _canadian_periods(forecasts, issued, zone):
    # Text issued after midnight can still start with the night before.
    day = issued.astimezone(zone).replace(hour=0, minute=0, second=0, microsecond=0) - timedelta(days=1)
    periods = []
    for f in forecasts:
        when = _dict(f.get("period"))
        value = _en(when.get("value"))
        span = period_span(value, day) if value else None
        if span:
            day = span[0]
        text = (_summary(f) or "").strip()
        name = _en(when.get("textForecastName")) or value
        if text and name:
            periods.append(Period(name=name, text=text, end=span[1] if span else None,
                                  fahrenheit=fahrenheit(_summary(f.get("temperatures")),
                                                        _summary(f.get("windChill")))))
    return tuple(periods)


_WEEKDAYS = ("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")


def period_span(name, start):
    """(day, end) of "Thursday" or "Thursday night", counting from ``start``, or
    None. A day is over at 6 PM and a night at 6 AM, as in the National Weather
    Service's forecasts."""
    words = name.lower().split()
    if not words or words[0] not in _WEEKDAYS:
        return None
    day = start + timedelta(days=(_WEEKDAYS.index(words[0]) - start.weekday()) % 7)
    is_night = words[1:2] == ["night"]
    return day, day + timedelta(hours=30 if is_night else 18)


# Numbers that might not be temperatures: "Highway 7", "4 PM", "10 km", "2.5"
_NOT_A_TEMPERATURE = re.compile(
    r"\b(?!High\b|Low\b)[A-Z][A-Za-z]* \d"
    r"|\d ?(?:%|percent|km|cm|mm|kilomet|met(?:re|er)|minute|hour|degree|[AaPp]\.?[Mm]\b)"
    r"|\d[.,:]\d")
_NUMBER = re.compile(r"\b(?:(minus|plus) )?(\d+|zero)\b")


def _converted(sentence):
    """Every number in the sentence as Fahrenheit, or None if one of them might
    not be a temperature, since a wrong number is worse than none."""
    if _NOT_A_TEMPERATURE.search(sentence) or not _NUMBER.search(sentence):
        return None

    def convert(m):
        celsius = 0 if m.group(2) == "zero" else int(m.group(2))
        value = round((-celsius if m.group(1) == "minus" else celsius) * 9 / 5 + 32)
        return f"minus {-value}" if value < 0 else str(value)

    return _NUMBER.sub(convert, sentence)


def fahrenheit(temperature, wind_chill):
    """The temperature and wind chill sentences with Fahrenheit numbers, for
    people who use Fahrenheit: "In Fahrenheit: low 21." Shown after the official
    text, which stays as it was written."""
    # Wind chill comes with other advice, such as "Risk of frostbite."
    chill = [s for s in (wind_chill or "").split(". ") if s.startswith("Wind chill")]
    sentences = [s.strip(". ") for s in [temperature or "", *chill]]
    joined = ". ".join(c for c in (_converted(s) for s in sentences if s) if c)
    return f"In Fahrenheit: {joined[0].lower()}{joined[1:]}." if joined else None
