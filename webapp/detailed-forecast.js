// Detailed forecasts: a weather service's own forecast in sentences, one
// paragraph for each day and night. The National Weather Service's for a U.S.
// place, and Environment Canada's for a Canadian one. Free, no key.
//
// The National Weather Service takes two requests: /points/<lat>,<lon> says
// which forecast area a place is in (kept for a day), and that area's forecast
// has the text (kept as long as the reply says, an hour at most).
//
// Environment Canada has text for about 840 places, so a city gets the nearest
// place's, named. Its text is metric only and writes "minus 6" in words. A
// period is named by weekday with no times, so its end is worked out here. Some
// places stopped being updated weeks ago and still say "Tonight", so old text is
// passed over. The service is experimental, so a change in its replies has to
// read as a failed load, never as "none here".
//
// The iOS app (WrittenForecastService.swift) and the Windows app
// (detailed_forecast_service.py) read the services the same way. No DOM access here, so it can be
// tested; app.js shows it.

const CANADA_CREDIT = 'Contains information licenced under the Data Server End-use Licence of Environment and Climate Change Canada.';
const CANADA_LICENCE_URL = 'https://eccc-msc.github.io/open-data/licence/readme_en/';

const DETAILED_FORECAST = {
    canadaSearches: [25, 100],                // how far to look for a place, in km: close by first
    canadaOldest: 24 * 60 * 60 * 1000,        // text this old has stopped being updated
    canadaLifetime: 15 * 60 * 1000,
    areaLifetime: 24 * 60 * 60 * 1000,
    timeout: 15000,
    retryDelay: 1000
};

// Only the parts used here: whole entries are ten times the size
const CANADA_PROPERTIES = [
    'identifier', 'name.en', 'forecastGroup.timestamp.en',
    'forecastGroup.forecasts.period.textForecastName.en',
    'forecastGroup.forecasts.period.value.en',
    'forecastGroup.forecasts.textSummary.en',
    'forecastGroup.forecasts.temperatures.textSummary.en',
    'forecastGroup.forecasts.windChill.textSummary.en'
].join(',');

// The service has no detailed forecast for this place, such as open water. Any
// other error means the load failed.
class NoDetailedForecastError extends Error {}

const detailedAreas = new Map();      // point -> { value: forecast address, expires }
const detailedForecasts = new Map();  // key -> { value: forecast, expires }

function keptValue(cache, key) {
    const kept = cache.get(key);
    return kept && kept.expires > Date.now() ? kept.value : null;
}

// Which service writes for a city: 'us', 'canada' or null. A saved city is only
// a name and coordinates, and this app always ends the name with the country, in
// English (the Windows app also allows for names without one). Places of the World
// names have no country, so those come from the places file. The National Weather
// Service has nothing for American Samoa.
function detailedForecastSource(name, placeCategories) {
    const place = placeCategories.flatMap(c => c.places).find(p => placeSavedName(p) === name);
    const country = (place && place.country) || name.split(',').pop().trim();
    if (country === 'Canada') return 'canada';
    if (name.includes('American Samoa')) return null;
    if (country.includes('United States') || name.includes('United States') ||
        ['Puerto Rico', 'U.S. Virgin Islands', 'Guam', 'Northern Mariana Islands'].includes(country)) return 'us';
    return null;
}

// The forecast for a place: { source, periods: [{ name, text, end, fahrenheit }],
// updated, unit, place, kilometers }. unit ('F' or 'C') is what's wanted where
// there's a choice. utcOffsetSeconds is the place's own, to tell when "Thursday
// night" is over in Canada.
function fetchDetailedForecast(source, lat, lon, unit, utcOffsetSeconds) {
    return source === 'canada'
        ? fetchCanadianForecast(lat, lon, utcOffsetSeconds)
        : fetchUSForecast(lat, lon, unit);
}

// One request, tried once more after a server error, which the National Weather
// Service often gets over in a moment.
async function getDetailedForecast(url, cache) {
    for (let attempt = 0; ; attempt++) {
        const response = await fetch(url, {
            cache,
            ...(AbortSignal.timeout ? { signal: AbortSignal.timeout(DETAILED_FORECAST.timeout) } : {})
        });
        if (response.ok) return response;
        if (response.status === 404) throw new NoDetailedForecastError(url);
        if (response.status < 500 || attempt) throw new Error(`Detailed forecast status ${response.status}`);
        await new Promise(resolve => setTimeout(resolve, DETAILED_FORECAST.retryDelay));
    }
}

function parsedTime(text) {
    const time = typeof text === 'string' ? Date.parse(text) : NaN;
    return Number.isNaN(time) ? null : time;
}

// ----- National Weather Service -----

async function fetchUSForecast(lat, lon, unit) {
    // Four decimals at most, with no trailing zeros, or it redirects
    const point = [lat, lon].map(v => Math.round(v * 10000) / 10000).join(',');
    const known = keptValue(detailedAreas, point);
    if (known) {
        try {
            return await fetchUSText(known, unit);
        } catch (error) {
            // A remembered area that's gone has been redrawn: look it up again
            if (!(error instanceof NoDetailedForecastError)) throw error;
        }
    }
    // no-store: its errors say they can be kept for a day
    const reply = await (await getDetailedForecast(`https://api.weather.gov/points/${point}`, 'no-store')).json();
    if (!reply || !reply.properties) throw new Error('Unreadable forecast area');
    const area = reply.properties.forecast;
    if (!area) throw new NoDetailedForecastError(point);
    if (!String(area).startsWith('https://api.weather.gov/')) throw new Error('Forecast address is elsewhere');
    detailedAreas.set(point, { value: area, expires: Date.now() + DETAILED_FORECAST.areaLifetime });
    return fetchUSText(area, unit);
}

async function fetchUSText(area, unit) {
    const url = `${area}?units=${unit === 'F' ? 'us' : 'si'}`;
    const kept = keptValue(detailedForecasts, url);
    if (kept) return kept;
    const response = await getDetailedForecast(url, 'no-store');
    const forecast = parseUSForecast(await response.json());
    detailedForecasts.set(url, {
        value: forecast,
        expires: Date.now() + detailedForecastLifetime(response.headers && response.headers.get('Cache-Control'))
    });
    return forecast;
}

// How long a reply says it's good for: at most an hour, and a few minutes if it doesn't say
function detailedForecastLifetime(cacheControl) {
    const match = /(?:^|[\s,])max-age=(\d+)/.exec(cacheControl || '');
    return (match ? Math.min(Number(match[1]), 3600) : 300) * 1000;
}

function parseUSForecast(reply) {
    const properties = (reply && reply.properties) || {};
    // The reply's own word, never the units asked for: a mislabeled 46 is a wrong forecast
    const unit = { us: 'F', si: 'C' }[properties.units];
    const periods = (Array.isArray(properties.periods) ? properties.periods : [])
        .filter(p => p && p.name && typeof p.detailedForecast === 'string' && p.detailedForecast.trim())
        .map(p => ({ name: p.name, text: p.detailedForecast.trim(), end: parsedTime(p.endTime), fahrenheit: null }));
    if (!unit || !periods.length) throw new Error('Unreadable detailed forecast');
    return { source: 'us', periods, updated: parsedTime(properties.updateTime), unit, place: null, kilometers: 0 };
}

// ----- Environment Canada -----

async function fetchCanadianForecast(lat, lon, utcOffsetSeconds) {
    const key = `${lat},${lon},${utcOffsetSeconds}`;
    const kept = keptValue(detailedForecasts, key);
    if (kept) return kept;
    for (const reach of DETAILED_FORECAST.canadaSearches) {
        let response;
        try {
            response = await getDetailedForecast(canadianForecastUrl(lat, lon, reach), 'default');
        } catch (error) {
            // An empty list is its answer for "none here", so a 404 means the service has moved
            throw error instanceof NoDetailedForecastError ? new Error('Detailed forecasts have moved') : error;
        }
        const forecast = nearestCanadianForecast(await response.json(), lat, lon, reach, utcOffsetSeconds);
        if (forecast) {
            detailedForecasts.set(key, { value: forecast, expires: Date.now() + DETAILED_FORECAST.canadaLifetime });
            return forecast;
        }
    }
    throw new NoDetailedForecastError(key);
}

// The places in a box that holds everything within reach km of a point
function canadianForecastUrl(lat, lon, reach) {
    const tall = reach / 111;
    // A degree of longitude narrows toward the pole. The northernmost place is at 82.5.
    const wide = tall / Math.max(Math.cos((Math.abs(lat) + tall) * Math.PI / 180), 0.05);
    const box = [Math.max(lon - wide, -180), Math.max(lat - tall, -90), Math.min(lon + wide, 180), Math.min(lat + tall, 90)];
    const params = new URLSearchParams({
        f: 'json', limit: '500', bbox: box.map(v => v.toFixed(3)).join(','), properties: CANADA_PROPERTIES
    });
    return `https://api.weather.gc.ca/collections/citypageweather-realtime/items?${params}`;
}

function kilometersBetween(lat1, lon1, lat2, lon2) {
    const rad = Math.PI / 180;
    const a = Math.sin((lat2 - lat1) * rad / 2) ** 2 +
        Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.sin((lon2 - lon1) * rad / 2) ** 2;
    return 2 * 6371.0088 * Math.asin(Math.min(1, Math.sqrt(a)));
}

const englishText = value => (value && typeof value.en === 'string' ? value.en : null);
const summaryText = value => englishText(value && value.textSummary);

// The nearest place's forecast that is still being updated, or null if none is within reach km
function nearestCanadianForecast(reply, lat, lon, reach, utcOffsetSeconds, now = Date.now()) {
    if (!reply || !Array.isArray(reply.features)) throw new Error('Unreadable detailed forecast');
    const places = reply.features.map(feature => {
        const properties = (feature && feature.properties) || {};
        const group = properties.forecastGroup || {};
        const at = feature && feature.geometry && feature.geometry.coordinates;
        return {
            name: englishText(properties.name),
            issued: parsedTime(englishText(group.timestamp)),
            forecasts: (Array.isArray(group.forecasts) ? group.forecasts : []).filter(Boolean),
            kilometers: Array.isArray(at) && at.length >= 2 ? kilometersBetween(lat, lon, at[1], at[0]) : NaN
        };
    });
    // A few places have an entry and no forecast. But when none of several has any
    // text, or none with text can be named and dated, the replies have changed.
    const withText = places.filter(p => p.forecasts.some(summaryText));
    const isReadable = withText.length ? withText.some(p => p.name && p.issued !== null) : places.length < 2;
    if (!isReadable) throw new Error('Detailed forecast replies have changed');

    const usable = places
        .filter(p => p.name && p.issued !== null && p.kilometers <= reach && now - p.issued < DETAILED_FORECAST.canadaOldest)
        .sort((a, b) => a.kilometers - b.kilometers);
    for (const p of usable) {
        const forecast = {
            source: 'canada', periods: canadianPeriods(p.forecasts, p.issued, utcOffsetSeconds),
            updated: p.issued, unit: 'C', place: p.name, kilometers: p.kilometers
        };
        if (currentPeriods(forecast, now).length) return forecast;
    }
    return null;
}

const HOUR_MS = 60 * 60 * 1000;
const PERIOD_WEEKDAYS = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'];

function canadianPeriods(forecasts, issued, utcOffsetSeconds) {
    const offset = utcOffsetSeconds * 1000;
    // Midnight at the start of the day before, there. Text issued after midnight
    // can still start with the night before.
    let day = Math.floor((issued + offset) / (24 * HOUR_MS)) * 24 * HOUR_MS - offset - 24 * HOUR_MS;
    const periods = [];
    for (const f of forecasts) {
        const value = englishText(f.period && f.period.value);
        const span = value ? periodSpan(value, day, offset) : null;
        if (span) day = span.day;
        const name = englishText(f.period && f.period.textForecastName) || value;
        const text = (summaryText(f) || '').trim();
        if (name && text) {
            periods.push({
                name, text, end: span ? span.end : null,
                fahrenheit: fahrenheitSentences(summaryText(f.temperatures), summaryText(f.windChill))
            });
        }
    }
    return periods;
}

// When "Thursday" or "Thursday night" is, counting from start (a midnight there).
// A day is over at 6 PM and a night at 6 AM, as in the National Weather Service's.
function periodSpan(name, start, offset) {
    const words = name.toLowerCase().split(/\s+/);
    const weekday = PERIOD_WEEKDAYS.indexOf(words[0]);
    if (weekday < 0) return null;
    const day = start + ((weekday - new Date(start + offset).getUTCDay() + 7) % 7) * 24 * HOUR_MS;
    return { day, end: day + (words[1] === 'night' ? 30 : 18) * HOUR_MS };
}

// Numbers that might not be temperatures: "Highway 7", "4 PM", "10 km", "2.5"
const NOT_A_TEMPERATURE = /\b(?!High\b|Low\b)[A-Z][A-Za-z]* \d|\d ?(?:%|percent|km|cm|mm|kilomet|met(?:re|er)|minute|hour|degree|[AaPp]\.?[Mm]\b)|\d[.,:]\d/;

// Every number in the sentence as Fahrenheit, or null if one of them might not be
// a temperature, since a wrong number is worse than none
function sentenceInFahrenheit(sentence) {
    if (NOT_A_TEMPERATURE.test(sentence) || !/\b(?:\d+|zero)\b/.test(sentence)) return null;
    return sentence.replace(/\b(?:(minus|plus) )?(\d+|zero)\b/g, (_, sign, number) => {
        const celsius = number === 'zero' ? 0 : Number(number);
        const value = Math.round((sign === 'minus' ? -celsius : celsius) * 9 / 5 + 32);
        return value < 0 ? `minus ${-value}` : `${value}`;
    });
}

// The temperature and wind chill sentences for people who use Fahrenheit: "In
// Fahrenheit: low 21." Shown after the official text, which stays as written.
function fahrenheitSentences(temperature, windChill) {
    // Wind chill comes with other advice, such as "Risk of frostbite."
    const chill = (windChill || '').split('. ').filter(s => s.startsWith('Wind chill'));
    const joined = [temperature || '', ...chill]
        .map(s => s.replace(/^[. ]+|[. ]+$/g, ''))
        .map(s => s && sentenceInFahrenheit(s))
        .filter(Boolean)
        .join('. ');
    return joined ? `In Fahrenheit: ${joined[0].toLowerCase()}${joined.slice(1)}.` : null;
}

// ----- What the page says -----

// The periods that aren't over yet
function currentPeriods(forecast, now = Date.now()) {
    return forecast.periods.filter(p => p.end === null || p.end > now);
}

function detailedPeriodText(period, unit) {
    return unit === 'F' && period.fahrenheit ? `${period.text} ${period.fahrenheit}` : period.text;
}

// Says once what the text doesn't: whose words these are, the unit, and how fresh they are
function detailedSourceLine(forecast, unit, distance, now = Date.now(), locale = undefined, timeZone = undefined) {
    let line = 'National Weather Service';
    if (forecast.source === 'canada') {
        line = `Environment Canada, for ${forecast.place}`;
        if (forecast.kilometers >= 10) {
            line += distance === 'mi'
                ? `, ${Math.round(forecast.kilometers / 1.609344)} miles away`
                : `, ${Math.round(forecast.kilometers)} kilometers away`;
        }
    }
    line += `. Temperatures in ${forecast.unit === 'F' ? 'Fahrenheit' : 'Celsius'}`;
    if (forecast.updated !== null) {
        const day = time => new Date(time).toLocaleDateString(locale, { timeZone });
        const parts = { hour: 'numeric', minute: '2-digit', timeZone };
        if (day(forecast.updated) !== day(now)) Object.assign(parts, { year: 'numeric', month: 'short', day: 'numeric' });
        line += `, updated ${new Date(forecast.updated).toLocaleString(locale, parts)}`;
    }
    line += '.';
    if (unit === 'F' && forecast.periods.some(p => p.fahrenheit)) line += ' Fahrenheit added by WeatherFast.';
    return line;
}

function noDetailedForecastText(name, source) {
    return source === 'canada'
        ? `Environment Canada has no current detailed forecast near ${name}.`
        : `The National Weather Service has no detailed forecast for ${name}.`;
}
