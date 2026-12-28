# Merged, not released yet

What's on main and in no build yet, for each app. When you cut a release, move its lines into that release's notes and delete them here. Add a line here with any change people would notice.

Don't bump versions or edit `docs/user-guide.md` ahead of a Windows release: either one publishes the user guide as soon as it's on main. Write the guide change here instead.

## Windows

Last released: 3.2.4.

Nothing waiting.

- Detailed Forecast: for places in the United States and Canada, Full Weather has the weather service's own forecast in sentences, one line for each day and each night. It's from the National Weather Service or Environment Canada. It comes after Today's Outlook. The first line names the source, the unit and the update time. Press Enter on "Press Enter here to show the whole week." for the rest. To turn it off, clear Detailed Forecast on the Current tab of Configure.
- In Full Weather, a slow alert check can no longer replace the answer from a newer one.
- When alerts or other parts of Full Weather arrive while you're reading, your place in the report stays put.

Guide change for `docs/user-guide.md`:
- In the list of sections under "Full Weather View", after Today's Outlook: "**Detailed Forecast** — for places in the United States and Canada, the weather service's own forecast in sentences. See below."
- In the same place, and in the table of buttons, Full Weather opens "the full report" instead of "the detailed forecast", so the name means one thing.
- A new section after "Alerts in the report", "### Detailed Forecast in the report": "For places in the United States and Canada, the report has the weather service's own forecast in sentences: one line for each day and each night, about a week ahead. It's from the National Weather Service in the U.S. and Environment Canada in Canada. The first line gives the source, whether temperatures are Fahrenheit or Celsius, and when the text was updated. Today and tonight show first. Press Enter on the line after them to show the whole week. In the U.S. the text follows your temperature unit. In Canada it's for the nearest place that has one, which is named first, and it's always in Celsius; if you use Fahrenheit, WeatherFast adds the temperatures in Fahrenheit at the end of each line. If it can't be loaded, the report says so, and Enter on the last line of the section tries again. Its numbers can differ a little from the rest of the report, which comes from Open-Meteo. It shows for today only. To turn it off, clear Detailed Forecast on the Current tab of Configure."
- Under the data sources: written text from the National Weather Service and Environment Canada, and "Contains information licenced under the [Data Server End-use Licence](https://eccc-msc.github.io/open-data/licence/readme_en/) of Environment and Climate Change Canada."

## Web

Last released: 2.4.5 (2026-12-05), with the bridges and beaches alert change.

- Detailed Forecast: for places in the United States and Canada, Full Weather Details has the weather service's own forecast in sentences, with a heading for each day and each night. It's from the National Weather Service or Environment Canada. Show Whole Week shows the rest. To turn it off, clear Detailed Forecast on the Current tab of Configure.
- Cities found by search or by your location are saved with English names, whatever the browser's language. Cities already saved keep their names.

This release has a new file to upload, `detailed-forecast.js`, and `.htaccess` changed: without it, browsers block Environment Canada. Raise `CACHE_NAME` and `RUNTIME_CACHE` in `service-worker.js`, and the `?v=` on the scripts in `index.html`.

## iOS

Last released: 1.6.2 (store label 1.6.2.4), 2026-12-16, with the bridges and beaches alert change (#169).

For internal TestFlight only so far, in 1.6.3:
- Written Forecast is now called Detailed Forecast (build 7, not uploaded yet). The lines below use the new name.
- Text that used to end in "..." now shows whole, at every text size: conditions in the 16-Day Forecast, the summary and city names in My Cities, the date at the top of My Cities, alert summaries, conditions in Browse, and the widgets (build 6).
- Detailed Forecast covers Canada too, with Environment Canada's text for the nearest place, and Fahrenheit added for people who use it (build 5).
- The app's own forecast agrees better with the detailed one (build 4): the Wind line in Current Conditions is in the unit it names (it gave km/h as mph), a day's low is the coming night's, a day with rain and snow gives both, and conditions use Apple Weather's own words, such as "Rain" instead of "Moderate rain".
- Detailed Forecast: the National Weather Service's forecast in sentences, for U.S. places (build 3).
- A city that can't load says why, instead of "Loading..." (build 2).
- Forecasts come from Open-Meteo's free service, with no paid key (build 1).

See `iOS/ReleaseNotes/TestFlight-1.6.3-build7-ReleaseNotes.txt`.
