# Merged, not released yet

What's on main and in no build yet, for each app. When you cut a release, move its lines into that release's notes and delete them here. Add a line here with any change people would notice.

Don't bump versions or edit `docs/user-guide.md` ahead of a Windows release: either one publishes the user guide as soon as it's on main. Write the guide change here instead.

## Windows

Last released: 3.2.4.

Nothing waiting.

## Web

Last released: 2.4.6 (2026-12-28), with Detailed Forecast.

Nothing waiting.

## iOS

Last released: 1.6.2 (store label 1.6.2.4), 2026-12-16, with the bridges and beaches alert change (#169).

For internal TestFlight only so far, in 1.6.3:
- Written Forecast is now called Detailed Forecast (build 7). The lines below use the new name.
- Text that used to end in "..." now shows whole, at every text size: conditions in the 16-Day Forecast, the summary and city names in My Cities, the date at the top of My Cities, alert summaries, conditions in Browse, and the widgets (build 6).
- Detailed Forecast covers Canada too, with Environment Canada's text for the nearest place, and Fahrenheit added for people who use it (build 5).
- The app's own forecast agrees better with the detailed one (build 4): the Wind line in Current Conditions is in the unit it names (it gave km/h as mph), a day's low is the coming night's, a day with rain and snow gives both, and conditions use Apple Weather's own words, such as "Rain" instead of "Moderate rain".
- Detailed Forecast: the National Weather Service's forecast in sentences, for U.S. places (build 3).
- A city that can't load says why, instead of "Loading..." (build 2).
- Forecasts come from Open-Meteo's free service, with no paid key (build 1).

See `iOS/ReleaseNotes/TestFlight-1.6.3-build7-ReleaseNotes.txt`.
