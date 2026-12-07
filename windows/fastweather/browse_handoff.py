"""What Browse hands the main list when cities are added from it.

Browse has usually just fetched each city's weather and checked its alerts.
Asking again seconds later, for a whole state, went over Open-Meteo's
per-minute limit, and refilling ~300 rows one by one after the dialog closed
risked another UI freeze. So Browse hands over what it has, and the main list
fills each row once with its final text and asks only for what's missing.

Kept free of wx so it can be tested without a window.
"""

from collections import namedtuple

MAX_AGE = 600  # seconds: older weather is fetched again rather than shown as current

Plan = namedtuple("Plan", "texts badges fetch_weather check_alerts")


def entry(city, now):
    """The hand-over for one Browse row (a dict from location_browser), or None.

    ``badge`` is None when Browse never finished checking alerts, or checked
    longer ago than MAX_AGE, and a string (maybe "") otherwise.
    """
    data = city.get("data")
    if not data or now - city.get("fetched", float("-inf")) > MAX_AGE:
        return None
    fresh = (city.get("alerts_checked")
             and now - city.get("alerts_at", float("-inf")) <= MAX_AGE)
    return {"data": data, "badge": city["badge"] if fresh else None}


def plan_add(added, handed, row_text):
    """How to fill the rows for ``added`` names.

    ``handed`` maps a saved name to an ``entry``. ``row_text(name, data)``
    builds a row's weather text (None if the data can't make one).

    Returns a Plan: row texts and alert badges to set before the list is
    rebuilt, the names whose weather must be fetched (their alerts are checked
    when it arrives, as always), and the names that have weather but whose
    alerts still need checking.
    """
    texts, badges, fetch, check = {}, {}, [], []
    for name in added:
        e = handed.get(name)
        text = row_text(name, e["data"]) if e else None
        if text is None:
            fetch.append(name)
            continue
        texts[name] = text
        if e["badge"] is None:
            check.append(name)
        else:
            badges[name] = e["badge"]
    return Plan(texts, badges, fetch, check)
