"""A weather service's own forecast in sentences, one paragraph per day or night.

The iOS app has the same feature (WrittenForecastService.swift), and the web app
too (detailed-forecast.js). Keep what they say the same.
"""

from dataclasses import dataclass
from datetime import datetime, timezone

KM_PER_MILE = 1.609344


@dataclass(frozen=True)
class Period:
    """One day or night, such as "Tonight" or "Christmas Day"."""

    name: str
    text: str
    end: datetime | None = None
    fahrenheit: str | None = None  # the app's own addition, for text only in Celsius

    def line(self, unit):
        """The whole period on one row, for someone who uses ``unit`` ("F" or "C")."""
        added = f" {self.fahrenheit}" if unit == "F" and self.fahrenheit else ""
        return f"{self.name}: {self.text}{added}"


@dataclass(frozen=True)
class DetailedForecast:
    periods: tuple
    updated: datetime | None
    unit: str  # what the text is written in: "F" or "C"
    place: str | None = None  # Environment Canada only: the place it was written for
    kilometers: float = 0.0   # and how far that is

    @property
    def is_canadian(self):
        return self.place is not None

    def suits(self, unit):
        """Whether this is what someone who uses ``unit`` should get. Environment
        Canada writes in metric only, so everyone gets that."""
        return self.is_canadian or self.unit == unit

    def current_periods(self, now=None):
        """The periods that aren't over yet."""
        now = now or datetime.now(timezone.utc)
        return [p for p in self.periods if p.end is None or p.end > now]

    def source_line(self, unit, distance="km", now=None, tz=None):
        """Says once what the text doesn't: whose words these are, the unit, and
        how fresh they are. Times are this PC's unless ``tz`` is given."""
        if self.is_canadian:
            line = f"Environment Canada, for {self.place}"
            if self.kilometers >= 10:
                line += (f", {self.kilometers / KM_PER_MILE:.0f} miles away" if distance == "mi"
                         else f", {self.kilometers:.0f} kilometers away")
        else:
            line = "National Weather Service"
        line += f". Temperatures in {'Fahrenheit' if self.unit == 'F' else 'Celsius'}"
        if self.updated:
            now = (now or datetime.now(timezone.utc)).astimezone(tz)
            updated = self.updated.astimezone(tz)
            when = updated.strftime("%I:%M %p").lstrip("0")
            if updated.date() != now.date():
                when = f"{updated.strftime('%b')} {updated.day}, {updated.year}, {when}"
            line += f", updated {when}"
        line += "."
        if unit == "F" and any(p.fahrenheit for p in self.periods):
            line += " Fahrenheit added by WeatherFast."
        return line
