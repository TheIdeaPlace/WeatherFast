# Merged, not released yet

What's on main and in no build yet, for each app. When you cut a release, move its lines into that release's notes and delete them here. Add a line here with any change people would notice.

Don't bump versions or edit `docs/user-guide.md` ahead of a Windows release: either one publishes the user guide as soon as it's on main. Write the guide change here instead.

## All three apps

- **Alerts at U.S. bridges and beaches pinned over water** (#169). At 22 places, such as Brooklyn Bridge, the Golden Gate Bridge and South Beach, the apps asked the National Weather Service only about the sea. They now ask about the nearest land too, so heat, flood and hurricane alerts show as well as marine ones, and "Couldn't check" no longer appears every time there's no marine alert. Places people already saved work too. Lake Pontchartrain Causeway uses the south shore, so alerts only for the north shore don't show.

## Windows

Last released: 3.2.1.

- User guide, under "Weather Alerts": delete the paragraph that starts "Some U.S. bridges and beaches in Places of the World are pinned over water".

## Web

Last released: 2.4.4. `places-of-the-world.json` and `places.js` changed, so upload them with `app.js`, and change the version in `index.html` and the cache names in `service-worker.js`. The new `app.js` needs the new `places.js`: with an old one from a browser's cache, every alert check would fail.

## iOS

Last in TestFlight: 1.6.2 (2).

- TestFlight notes: delete the "Known" line about bridges and beaches.
