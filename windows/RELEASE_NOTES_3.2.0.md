WeatherFast 3.2.0 for Windows makes Historical Weather easier to page through. It updates 3.1.0, and WeatherFast offers it to you the next time it starts.

## Added

- **Previous Year and Next Year in Daily Browse.** When you browse a run of days, **Previous Year** and **Next Year** show the same days in the year before or after, so you can compare a stretch of days across years without going back to the date picker.
- **Step buttons on every Historical Weather tab.** **Previous Day** and **Next Day** on Single Day, **Previous 20 Years** and **Next 20 Years** on Multi-Year (the buttons name the count you set), and **Previous 7 Days** and **Next 7 Days** on Daily Browse (they name the run length you set). Each loads as soon as you press it.

## Fixed

- **February 29 across years.** Multi-Year on February 29 now shows February 28 in years without a February 29. Before, three of every four years showed as unavailable.
- **A Historical Weather load that fails is now read out.** Focus moves to the message. Before, the error appeared while focus stayed on Load, so nothing was read.
- **Recent days in Historical Weather.** WeatherFast no longer saves empty results, or the last ten days (which are still partial), in its permanent cache, so a recent day that once came back blank now loads. A city whose time zone is behind your computer's also gets today's data.
