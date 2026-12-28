/**
 * Detailed Forecast in Full Weather: what's asked for, what's made of the answers,
 * and what the section says. Replies are the services' own from December 2026,
 * cut down. The Windows tests (test_detailed_forecast.py) cover the same cases.
 */

import { axe, toHaveNoViolations } from 'jest-axe';
import { loadApp, read, until, sleep, $ } from './helpers/loadApp';

expect.extend(toHaveNoViolations);

const HOUR = 60 * 60 * 1000;
const EASTERN = -5 * 3600;
const EVENING = Date.parse('2026-12-24T02:15:00Z');  // Wednesday 9:15 PM in Toronto
const MONONA = ['Monona, Wisconsin, United States', 43.07, -89.38];
const TORONTO = ['Toronto, Ontario, Canada', 43.6534817, -79.3839347];
const POINTS = { properties: { forecast: 'https://api.weather.gov/gridpoints/MKX/89,61/forecast' } };
const iso = ms => new Date(ms).toISOString();

const us = (units = 'us') => ({ properties: { units, updateTime: iso(Date.now() - HOUR), periods: [
    { name: 'Tonight', endTime: iso(Date.now() + 6 * HOUR), detailedForecast: 'Rain, with a low around 46.' },
    { name: 'Saturday', endTime: iso(Date.now() + 18 * HOUR), detailedForecast: 'Partly sunny, with a high near 39.' },
    { name: 'Saturday Night', endTime: iso(Date.now() + 30 * HOUR), detailedForecast: 'Partly cloudy <b>.' },
    { name: 'Sunday', endTime: iso(Date.now() + 42 * HOUR), detailedForecast: 'Sunny.' },
    { name: 'Empty', endTime: iso(Date.now() + 54 * HOUR), detailedForecast: '  ' }
] } });

function place(name, lat, lon, issued = '2026-12-23T22:50:00Z', periods = [
    ['Tonight', 'Wednesday night', 'Rain. Wind southeast 20 km/h. Low 9.', 'Low 9.'],
    ['Thursday', 'Thursday', 'Periods of rain. Temperature falling to minus 1 in the afternoon.',
        'Temperature falling to minus 1 in the afternoon.']
]) {
    return { geometry: { type: 'Point', coordinates: [lon, lat] }, properties: { name: { en: name }, forecastGroup: {
        timestamp: { en: issued },
        forecasts: periods.map(([label, value, text, temperature]) => ({
            period: { textForecastName: { en: label }, value: { en: value } },
            textSummary: { en: text }, temperatures: { textSummary: { en: temperature } } }))
    } } };
}
const reply = (...features) => ({ type: 'FeatureCollection', features });
const tomorrowIn = (name, lat, lon) => {
    const day = new Date(Date.now() + EASTERN * 1000 + 24 * HOUR).toLocaleDateString('en-US', { weekday: 'long', timeZone: 'UTC' });
    return place(name, lat, lon, iso(Date.now() - HOUR), [[day, day, 'Sunny. High minus 3.', 'High minus 3.']]);
};

let asked, answers;
beforeEach(async () => {
    asked = [];
    // [part of the address, status, body, Cache-Control], first match wins
    answers = [['/points/', 200, POINTS], ['units=si', 200, us('si'), 'max-age=3600'], ['/forecast', 200, us(), 'max-age=3600']];
    loadApp();
    window.__t.DETAILED_FORECAST.retryDelay = 0;
    await until(() => window.__t.nwsPlaceNames.size > 0);
    const usual = global.fetch.getMockImplementation();
    global.fetch.mockImplementation(async (url, options) => {
        const u = String(url);
        if (!/gov\/(points|gridpoints)|weather\.gc\.ca/.test(u)) return usual(url);
        asked.push(u);
        expect(options.cache).toBe(u.includes('gc.ca') ? 'default' : 'no-store');
        const [, status, body, cache] = answers.find(([part]) => u.includes(part));
        return { ok: status < 400, status, headers: { get: () => cache || null }, json: async () => body };
    });
    jest.spyOn(console, 'error').mockImplementation(() => {});
    jest.spyOn(console, 'log').mockImplementation(() => {});
});
afterEach(() => { console.error.mockRestore(); console.log.mockRestore(); });

const section = () => $('detailed-forecast');
const texts = () => [...section().querySelectorAll('h4, h5, p')].filter(e => !e.closest('[hidden]')).map(e => e.textContent);
const button = () => section().querySelector('button');
async function open(city) {
    await window.__t.showFullWeather(...city);
    await until(() => !section() || section().hidden || !texts().includes('Loading the detailed forecast...'));
}

test('places are looked up in English, because the country name picks the source', async () => {
    global.fetch = window.fetch = jest.fn(async () => ({ ok: true, json: async () => [] }));
    await window.__t.geocodeCity('Madison');
    await window.__t.reverseGeocode(43.07, -89.4);
    const languages = global.fetch.mock.calls.map(([url]) => new URL(url).searchParams.get('accept-language'));
    expect(languages).toEqual(['en', 'en']);
});

describe('the section', () => {
    test('comes after Current Conditions, with two periods and the source first', async () => {
        await open(MONONA);
        await until(() => button());
        const headings = [...document.querySelectorAll('#weather-details-content h4')].map(h => h.textContent);
        expect(headings).toEqual(['Current Conditions', 'Detailed Forecast', 'Next 24 Hours', '16-Day Forecast']);
        const [heading, source, ...rest] = texts();
        expect(heading).toBe('Detailed Forecast');
        expect(source).toMatch(/^National Weather Service\. Temperatures in Fahrenheit, updated .*\d:\d\d.*\.$/);
        expect(rest).toEqual(['Tonight', 'Rain, with a low around 46.', 'Saturday', 'Partly sunny, with a high near 39.']);
        expect(await axe(section())).toHaveNoViolations();
    });

    test('Show Whole Week moves to the first new day, and Show Less keeps the button', async () => {
        await open(MONONA);
        await until(() => button());
        button().focus();
        button().click();
        expect(document.activeElement.textContent).toBe('Saturday Night');
        expect(texts()).toContain('Partly cloudy <b>.');  // text, never markup
        expect(texts()).toContain('Sunday');
        expect(button().textContent).toBe('Show Less');
        button().focus();
        button().click();
        expect(texts()).not.toContain('Sunday');
        expect(document.activeElement).toBe(button());
    });

    test('a failure offers Try Again, which moves to the text when it works', async () => {
        const good = answers;
        answers = [['/points/', 502, {}]];
        await open(MONONA);
        await until(() => button());
        expect(texts()).toEqual(['Detailed Forecast', "Couldn't load the detailed forecast."]);
        expect(asked).toHaveLength(2);
        const spoken = () => document.querySelector('#weather-details-dialog .sr-announcer').textContent;

        button().focus();
        button().click();
        await until(() => spoken() === "Still couldn't load the detailed forecast");
        expect(document.activeElement).toBe(button());

        answers = good;
        button().click();
        await until(() => texts().includes('Tonight'));
        await sleep(10);
        expect(document.activeElement.textContent).toMatch(/^National Weather Service/);
    });

    test('a place with none says so', async () => {
        answers = [['/points/', 404, {}]];
        await open(MONONA);
        await until(() => texts().length === 2);
        expect(texts()[1]).toBe(`The National Weather Service has no detailed forecast for ${MONONA[0]}.`);
        expect(button()).toBeNull();
    });

    test('Canada: the place, added Fahrenheit and the credit', async () => {
        answers = [['gc.ca', 200, reply(tomorrowIn('Toronto', 43.65, -79.38))]];
        await open(TORONTO);
        await until(() => section().querySelector('a'));
        expect(texts()[1]).toMatch(/^Environment Canada, for Toronto\. Temperatures in Celsius, .* Fahrenheit added by WeatherFast\.$/);
        expect(texts()[3]).toBe('Sunny. High minus 3. In Fahrenheit: high 27.');
        expect(section().querySelector('a').textContent).toMatch(/^Contains information licenced under/);
    });

    test('is not there elsewhere, or when turned off', async () => {
        await open(['London, England, United Kingdom', 51.5, -0.12]);
        await sleep(20);
        expect(section().hidden).toBe(true);
        window.__t.currentConfig.current.detailed_forecast = false;
        await open(MONONA);
        await sleep(20);
        expect(section().hidden).toBe(true);
        expect(asked).toEqual([]);
    });

    test('text for a city that was closed does not show under the next one', async () => {
        await window.__t.showFullWeather(...MONONA);
        await open(['London, England, United Kingdom', 51.5, -0.12]);
        await sleep(30);
        expect(section().hidden).toBe(true);
    });

    test('is on for people with settings saved before it existed', () => {
        const old = JSON.parse(JSON.stringify(window.__t.currentConfig));
        delete old.current.detailed_forecast;
        localStorage.getItem.mockReturnValue(JSON.stringify(old));
        window.__t.loadConfigFromStorage();
        expect(window.__t.currentConfig.current.detailed_forecast).toBe(true);
        localStorage.getItem.mockReturnValue(null);
    });
});

describe('requests', () => {
    const get = (unit = 'F') => window.fetchDetailedForecast('us', 43.0349931, -87.922497, unit, 0);

    test('the area, then its text, both kept', async () => {
        await get();
        await get();
        expect(asked).toEqual(['https://api.weather.gov/points/43.035,-87.9225',
            'https://api.weather.gov/gridpoints/MKX/89,61/forecast?units=us']);
        expect((await get('C')).unit).toBe('C');
        expect(asked).toHaveLength(3);
    });

    test('text out of date is asked for again, and a redrawn area is looked up again', async () => {
        answers = [['/points/', 200, POINTS], ['/forecast', 200, us(), 'max-age=0']];
        await get();
        answers = [['/points/', 200, { properties: { forecast: 'https://api.weather.gov/gridpoints/MKX/90,62/forecast' } }],
            ['90,62', 200, us()], ['89,61', 404, {}]];
        expect((await get()).periods[0].name).toBe('Tonight');
    });

    test('an address elsewhere is refused', async () => {
        answers = [['/points/', 200, { properties: { forecast: 'https://api.weather.gov.example.com/forecast' } }]];
        await expect(get()).rejects.toThrow('elsewhere');
        expect(asked).toHaveLength(1);
    });

    test('no forecast in the area entry is "none here"; an unreadable one is a failure', async () => {
        answers = [['/points/', 200, { properties: { forecast: null } }]];
        await expect(get()).rejects.toBeInstanceOf(window.__t.NoDetailedForecastError);
        answers = [['/points/', 200, {}]];
        await expect(get()).rejects.not.toBeInstanceOf(window.__t.NoDetailedForecastError);
    });

    test('Canada looks further, and says when there is none', async () => {
        const canada = () => window.fetchDetailedForecast('canada', TORONTO[1], TORONTO[2], 'F', EASTERN);
        answers = [['gc.ca', 200, reply(tomorrowIn('Barrie', 44.38, -79.7))]];
        expect((await canada()).place).toBe('Barrie');
        expect(asked).toHaveLength(2);
        await canada();
        expect(asked).toHaveLength(2);
        window.__t.detailedForecasts.clear();
        answers = [['gc.ca', 200, reply()]];
        await expect(canada()).rejects.toBeInstanceOf(window.__t.NoDetailedForecastError);
        answers = [['gc.ca', 404, {}]];
        await expect(canada()).rejects.toThrow('moved');
    });
});

describe('reading the replies', () => {
    const nearest = (data, { at = TORONTO.slice(1), reach = 25, now = EVENING } = {}) =>
        window.nearestCanadianForecast(data, at[0], at[1], reach, EASTERN, now);

    test('which service writes for a city', () => {
        const categories = window.parsePlaceCategories(JSON.parse(read('places-of-the-world.json')));
        const source = name => window.detailedForecastSource(name, categories);
        for (const name of [MONONA[0], 'Maui, Hawaii, United States of America', 'Golden Gate Bridge, San Francisco',
            'San Juan, Puerto Rico', 'Hagatna, Guam']) expect(source(name)).toBe('us');
        for (const name of [TORONTO[0], 'Lions Gate Bridge, Vancouver']) expect(source(name)).toBe('canada');
        for (const name of ['London, United Kingdom', 'Pago Pago, American Samoa, United States', 'Tbilisi, Georgia'])
            expect(source(name)).toBeNull();
    });

    test('unreadable U.S. replies fail', () => {
        for (const data of [null, {}, { properties: { units: 'us', periods: [] } }, us('kelvin')])
            expect(() => window.parseUSForecast(data)).toThrow();
    });

    test('the nearest place that is still updated', () => {
        const old = place('Greater Sudbury', 46.49, -81, '2026-12-09T18:00:00Z');
        const at = [46.49, -81];
        expect(nearest(reply(old, place('Sudbury', 46.49, -81)), { at }).place).toBe('Sudbury');
        expect(nearest(reply(old), { at })).toBeNull();
        expect(nearest(reply(place('Barrie', 44.38, -79.7)))).toBeNull();
        expect(nearest(reply(place('Barrie', 44.38, -79.7)), { reach: 100 })).not.toBeNull();
        expect(nearest(reply())).toBeNull();
    });

    test('changed Canadian replies fail', () => {
        const two = JSON.stringify(reply(place('Toronto', 43.65, -79.38), place('Markham', 43.88, -79.26)));
        for (const data of [null, {}, JSON.parse(two.replace(/textSummary/g, 'summary')),
            reply(place('Toronto', 43.65, -79.38, 'December 23x'))]) expect(() => nearest(data)).toThrow();
    });

    test.each([
        ['2026-12-24T10:59:00Z', undefined, ['Tonight', 'Thursday']],
        ['2026-12-24T11:00:00Z', undefined, ['Thursday']],
        ['2026-12-24T22:49:00Z', undefined, ['Thursday']],
        ['2026-12-24T23:00:00Z', '2026-12-24T00:00:00Z', null],
        ['2026-12-24T07:00:00Z', '2026-12-24T06:30:00Z', ['Tonight', 'Thursday']],
        ['2026-12-24T11:30:00Z', '2026-12-24T06:30:00Z', ['Thursday']]
    ])('at %s, issued %s: %j', (at, issued, names) => {
        const now = Date.parse(at);
        const forecast = nearest(reply(place('Toronto', 43.65, -79.38, issued)), { now });
        expect(forecast && window.currentPeriods(forecast, now).map(p => p.name)).toEqual(names);
    });

    test('the source line', () => {
        const line = (data, options, unit, distance) => window.detailedSourceLine(nearest(data, options), unit, distance,
            EVENING, 'en-US', 'America/Toronto').replace(/\u202f/g, ' ');
        expect(line(reply(place('Toronto', 43.65, -79.38)), {}, 'C', 'km'))
            .toBe('Environment Canada, for Toronto. Temperatures in Celsius, updated 5:50 PM.');
        expect(line(reply(place('Barrie', 44.38, -79.7)), { reach: 100 }, 'F', 'mi'))
            .toBe('Environment Canada, for Barrie, 53 miles away. Temperatures in Celsius, updated 5:50 PM. Fahrenheit added by WeatherFast.');
        expect(line(reply(place('Toronto', 43.65, -79.38, '2026-12-23T03:34:00Z')), {}, 'C', 'km'))
            .toContain('updated Dec 22, 2026, 10:34 PM.');
    });

    test.each([
        ['Low 9.', null, 'In Fahrenheit: low 48.'],
        ['High zero.', null, 'In Fahrenheit: high 32.'],
        ['High 8 with temperature falling to minus 2 in the afternoon.', null,
            'In Fahrenheit: high 46 with temperature falling to 28 in the afternoon.'],
        ['Low minus 6 except minus 12 near the Trans-Canada Highway.', null,
            'In Fahrenheit: low 21 except 10 near the Trans-Canada Highway.'],
        ['Low minus 23.', 'Wind chill minus 23 this evening and minus 30 overnight. Risk of frostbite.',
            'In Fahrenheit: low minus 9. Wind chill minus 9 this evening and minus 22 overnight.'],
        [null, null, null],
        ['Temperature falling.', null, null],
        ['High 12 except 8 north of Highway 7.', null, null],
        ['Temperature falling to 3 after 4 p.m.', null, null],
        ['High 5 within 10 km of the lake.', null, null]
    ])('Fahrenheit for %j', (temperature, chill, expected) => {
        expect(window.fahrenheitSentences(temperature, chill)).toBe(expected);
    });
});

test('the page may reach both services, and works offline with the new file', () => {
    expect(read('.htaccess')).toMatch(/connect-src[^;]*api\.weather\.gov[^;]*api\.weather\.gc\.ca/);
    expect(read('service-worker.js')).toContain("'./detailed-forecast.js'");
});
