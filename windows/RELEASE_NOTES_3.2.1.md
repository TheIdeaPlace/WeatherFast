WeatherFast 3.2.1 for Windows fixes what the app says about weather alerts, and what it says when something goes wrong. It updates 3.2.0, and WeatherFast offers it to you the next time it starts.

## Fixed

- **"No active alerts" only when that's known.** At places such as the Bahamas, or a bridge pinned over the water, the National Weather Service may answer only for the sea. WeatherFast could take that as "No active alerts". It now checks that the land is covered too. Browse Weather Alerts no longer says there are no alerts when the reply had no alert list in it.
- **Places with no alert service say so.** For a city such as London, the Weather Alerts window used to say the check failed. It now says "WeatherFast has no alert service for London, England, United Kingdom. This does not mean there are no alerts." For a Canadian city, it adds that Browse Weather Alerts covers Canada.
- **A failed alert check says the same thing everywhere.** For example: "Couldn't check alerts for Madison, Wisconsin, United States. This does not mean there are no alerts." The reason is on the next line.
- **Errors are in plain words.** With no internet, WeatherFast used to show long technical text, and a screen reader read all of it. It now says, for example, "Can't reach the National Weather Service. Check your internet connection." The technical details go to `errors.log` in `%APPDATA%\WeatherFast`. Web addresses in it leave out the part that holds a place or a search. Read it before you share it, because an unexpected error can still include other details.
- **More U.S. territories.** City rows and Full Weather now check alerts for Guam, the Northern Mariana Islands, American Samoa and the U.S. Virgin Islands.
- **After a failed city search,** focus goes back to the search box, and the status bar no longer stays on "Searching...".
- **A blocked update.** If Windows won't start a downloaded installer, WeatherFast says so and stays open.

## Known

- Some U.S. bridges and beaches in Places of the World, such as Brooklyn Bridge and South Beach, are pinned over water. When there's no marine alert, they say "Couldn't check alerts", and trying again won't change that.
