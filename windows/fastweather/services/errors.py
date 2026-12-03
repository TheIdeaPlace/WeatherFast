"""Turns a failure into a sentence a person can use.

Python's own text for a network failure ("HTTPSConnectionPool(host=...): Max
retries exceeded...") used to be put on screen, where a screen reader read all
of it (#137). ``plain`` says which service failed and what to do, and the
technical text goes to errors.log in the user's data folder.

Kept free of wx so it can be tested.
"""

import logging
import os
from logging.handlers import RotatingFileHandler
from urllib.parse import urlsplit

import requests

log = logging.getLogger("fastweather.errors")
log.addHandler(logging.NullHandler())
log.propagate = False

# Host (or the end of one) -> how a sentence names it
_SERVICES = (
    ("api.weather.gov", "the National Weather Service"),
    ("weather.gc.ca", "Environment Canada"),
    ("open-meteo.com", "Open-Meteo"),
    ("nominatim.openstreetmap.org", "the place search"),
    ("ipapi.co", "the location lookup"),
    ("github.com", "GitHub"),
    ("githubusercontent.com", "GitHub"),
)


class PlainError(RuntimeError):
    """A failure whose message is already a sentence to show as it is."""


def start_log(folder):
    """Write technical details to ``folder``/errors.log, at most about 200 KB."""
    try:
        handler = RotatingFileHandler(os.path.join(folder, "errors.log"), maxBytes=100_000,
                                      backupCount=1, encoding="utf-8", delay=True)
    except OSError:
        return
    handler.setFormatter(logging.Formatter("%(asctime)s %(message)s"))
    log.addHandler(handler)


def _service(error):
    request = getattr(error, "request", None)
    response = getattr(error, "response", None)
    url = getattr(request, "url", None) or getattr(response, "url", None) or ""
    host = urlsplit(url).hostname or ""
    for end, name in _SERVICES:
        if host == end or host.endswith("." + end):
            return name
    return "the service"


def _sentence(text):
    return text[:1].upper() + text[1:]


def plain(error):
    """The sentence to show for an exception. Never empty, never technical."""
    log.warning("%s: %s", type(error).__name__, error)
    if isinstance(error, PlainError):
        return str(error) or "Something went wrong."
    service = _service(error)
    if isinstance(error, requests.HTTPError):
        status = error.response.status_code if error.response is not None else None
        if status == 429:
            return _sentence(f"{service} is busy. Try again in a few minutes.")
        detail = f" ({status})" if status else ""
        return _sentence(f"{service} answered with an error{detail}. Try again in a few minutes.")
    # A connect timeout is both kinds; offline is the likelier reason
    if isinstance(error, requests.ConnectionError):
        return f"Can't reach {service}. Check your internet connection."
    if isinstance(error, requests.Timeout):
        return _sentence(f"{service} took too long to answer. Try again in a few minutes.")
    if isinstance(error, requests.JSONDecodeError):
        return _sentence(f"{service} sent a reply WeatherFast couldn't read. Try again in a few minutes.")
    if isinstance(error, requests.RequestException):
        return f"Couldn't get an answer from {service}. Try again in a few minutes."
    if isinstance(error, OSError) and error.strerror:
        return f"{error.strerror}."
    return f"Something went wrong ({type(error).__name__}). Details are in WeatherFast's errors.log."
