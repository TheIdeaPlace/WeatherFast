"""Weather value helpers: WMO weather-code descriptions and cloud-cover buckets.

The WMO code table was defined in the original monolith but not used for
display (the code fell back to cloud-cover buckets). It is preserved here so
Phase 1 can wire it into condition text without behavior change in Phase 0.

Also finds "today" and "this hour" in a forecast. The Full Weather fetch starts
seven days back, so the first entry of its arrays is a week ago, not today.
"""

from datetime import datetime, timedelta, timezone

# WMO Weather interpretation codes (WW)
WEATHER_CODE_DESCRIPTION = {
    0: "Clear sky",
    1: "Mainly clear", 2: "Partly cloudy", 3: "Overcast",
    45: "Fog", 48: "Depositing rime fog",
    51: "Light drizzle", 53: "Moderate drizzle", 55: "Dense drizzle",
    56: "Light freezing drizzle", 57: "Dense freezing drizzle",
    61: "Slight rain", 63: "Moderate rain", 65: "Heavy rain",
    66: "Light freezing rain", 67: "Heavy freezing rain",
    71: "Slight snow fall", 73: "Moderate snow fall", 75: "Heavy snow fall",
    77: "Snow grains",
    80: "Slight rain showers", 81: "Moderate rain showers", 82: "Violent rain showers",
    85: "Slight snow showers", 86: "Heavy snow showers",
    95: "Thunderstorm",
    96: "Thunderstorm with slight hail", 99: "Thunderstorm with heavy hail",
}


def describe_weather_code(code):
    """Return a human description for a WMO weather code, or None if unknown."""
    return WEATHER_CODE_DESCRIPTION.get(code)


def condition_summary(weather_code, cloud_cover=None):
    """Best-available short condition text: WMO code, else cloud bucket."""
    desc = describe_weather_code(weather_code)
    if desc:
        return desc
    cloud = describe_cloud_cover(cloud_cover)
    return cloud.title() if cloud else "—"


def describe_cloud_cover(cc):
    """Bucket a cloud-cover percentage into a description (matches monolith)."""
    if cc is None:
        return None
    if cc <= 12:
        return "clear"
    elif cc <= 37:
        return "mostly clear"
    elif cc <= 62:
        return "partly cloudy"
    elif cc <= 87:
        return "mostly cloudy"
    return "cloudy"


def today_index(data):
    """Index of today in the daily arrays: the day the current reading is in.

    That reading's time is local to the city, so this is the city's own date
    even when it's already tomorrow, or still yesterday, on this PC.
    """
    days = (data.get("daily") or {}).get("time") or []
    today = str((data.get("current") or {}).get("time") or "")[:10]
    return days.index(today) if today and today in days else 0


def hour_index(times, now):
    """Index in hourly ``times`` of the hour ``now`` is in, or None.

    Current readings come every 15 minutes ("2026-12-27T18:45") and hourly
    entries on the hour, so the two only match exactly on the hour.
    """
    hour = f"{now[:13]}:00" if now else None
    return times.index(hour) if hour in times else None


def local_now(data, now_utc=None):
    """The time where the forecast is, as "YYYY-MM-DDTHH:MM": the current
    reading's time, or the clock and the place's UTC offset without one."""
    reading = (data.get("current") or {}).get("time")
    if reading:
        return reading
    now_utc = now_utc or datetime.now(timezone.utc)
    local = now_utc + timedelta(seconds=data.get("utc_offset_seconds") or 0)
    return local.strftime("%Y-%m-%dT%H:%M")
