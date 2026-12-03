/**
 * Weather alerts: "no alerts", "couldn't check" and "no alert service here" are
 * three different answers, and only the first may be said as "no active alerts".
 */

import { loadApp, read, state, until } from './helpers/loadApp';

const MONONA = 'Monona, Wisconsin, United States';  // not a starter city, so never cached at startup
const spoken = () => document.getElementById('sr-announcer')?.textContent || '';

// Answer NWS alert requests with this; everything else as usual
function nwsAnswers(answer, part = 'api.weather.gov/alerts') {
    const usual = global.fetch.getMockImplementation();
    global.fetch.mockImplementation(async url =>
        String(url).includes(part) ? answer() : usual(url));
}
const reply = (status, body) => async () => ({ ok: status < 400, status, json: async () => body });
const OUT_OF_BOUNDS = reply(400, { status: 400, detail: 'Parameter "point" is invalid: out of bounds' });

async function pressAlerts(name, coords) {
    const { cities, currentConfig, switchView, alertsCache } = window.__t;
    Object.keys(cities).forEach(k => delete cities[k]);
    Object.keys(alertsCache).forEach(k => delete alertsCache[k]);
    cities[name] = coords;
    currentConfig.defaultView = 'list';
    switchView('list');
    await until(() => document.getElementById('list-alert-btn'));
    document.getElementById('list-alert-btn').click();
    await until(() => spoken().includes('lert'));
    return spoken();
}

describe('weather alerts', () => {
    beforeEach(async () => {
        state.alertsFor = () => [];
        state.landZones = [{}];
        loadApp();
        await until(() => window.__t.nwsPlaceNames.size > 0);
        jest.spyOn(console, 'error').mockImplementation(() => {});
    });
    afterEach(() => console.error.mockRestore());

    test('NWS answering with none is "no active alerts"', async () => {
        expect(await pressAlerts(MONONA, [43.07, -89.38])).toBe(`No active weather alerts for ${MONONA}`);
    });

    test.each([
        ['a server error', reply(503, {})],
        ['a 400 that is not about coverage', reply(400, { detail: 'bad request' })],
        ['a reply with no alert list', reply(200, {})],
        ['no network', async () => { throw new TypeError('Failed to fetch'); }]
    ])('%s is "couldn\'t check"', async (_, answer) => {
        nwsAnswers(answer);
        expect(await pressAlerts(MONONA, [43.07, -89.38])).toBe(
            `Couldn't check alerts for ${MONONA}. This does not mean there are no alerts.`);
    });

    test('a place far from the US is not covered, and NWS is not asked', async () => {
        global.fetch.mockClear();
        expect(await pressAlerts('London, United Kingdom', [51.5, -0.12])).toBe(
            'WeatherFast has no alert service for London, United Kingdom. This does not mean there are no alerts.');
        expect(global.fetch.mock.calls.some(([u]) => String(u).includes('api.weather.gov'))).toBe(false);
    });

    test('a place NWS calls out of bounds is not covered, and is asked about once', async () => {
        nwsAnswers(OUT_OF_BOUNDS);
        const { fetchWeatherAlerts } = window.__t;
        await expect(fetchWeatherAlerts('Toronto, Canada', 43.65, -79.38)).rejects.toThrow();
        global.fetch.mockClear();
        expect(await pressAlerts('Toronto, Canada', [43.65, -79.38])).toMatch(/^WeatherFast has no alert service for Toronto/);
        expect(global.fetch.mock.calls.some(([u]) => String(u).includes('api.weather.gov'))).toBe(false);
    });

    test('an empty answer that only covers the sea is not "no alerts"', async () => {
        state.landZones = [];
        expect(await pressAlerts('Marsh Harbour, Bahamas', [26.54, -77.06])).toMatch(
            /^WeatherFast has no alert service for Marsh Harbour/);
    });

    test.each([MONONA, 'Golden Gate Bridge, San Francisco'])('only the sea covered at %s is "couldn\'t check"', async name => {
        state.landZones = [];
        expect(await pressAlerts(name, [43.07, -89.38])).toBe(
            `Couldn't check alerts for ${name}. This does not mean there are no alerts.`);
    });

    test('a place pinned over water is asked about there and on land', async () => {
        const brooklyn = JSON.parse(read('places-of-the-world.json')).categories
            .flatMap(c => c.places).find(p => p.name === 'Brooklyn Bridge');
        global.fetch.mockClear();
        expect(await pressAlerts('Brooklyn Bridge, New York', [brooklyn.lat, brooklyn.lon])).toBe(
            'No active weather alerts for Brooklyn Bridge, New York');
        const asked = global.fetch.mock.calls.map(([u]) => String(u)).filter(u => u.includes('api.weather.gov'));
        const [pin, land] = [`point=${brooklyn.lat},${brooklyn.lon}`, `point=${brooklyn.alertLat},${brooklyn.alertLon}`];
        expect(asked.some(u => u.includes('/alerts') && u.endsWith(pin))).toBe(true);
        expect(asked.some(u => u.includes('/alerts') && u.endsWith(land))).toBe(true);
        const zones = asked.filter(u => u.includes('/zones'));
        expect(zones).toHaveLength(1);
        expect(zones[0].endsWith(land)).toBe(true);

        // Alerts over the water and on land are both shown, and one at both only once
        const alert = id => ({ properties: { id, event: id, severity: 'Severe' } });
        const check = () => {
            Object.keys(window.__t.alertsCache).forEach(k => delete window.__t.alertsCache[k]);
            return window.__t.fetchWeatherAlerts('Brooklyn Bridge, New York', brooklyn.lat, brooklyn.lon);
        };
        state.alertsFor = u => u.endsWith(pin) ? [alert('Gale Warning'), alert('Flood Warning')]
            : [alert('Flood Warning'), alert('Heat Advisory')];
        expect((await check()).map(a => a.event)).toEqual(['Gale Warning', 'Flood Warning', 'Heat Advisory']);

        // Either one failing is a failed check
        for (const down of [pin, land]) {
            const usual = global.fetch.getMockImplementation();
            global.fetch.mockImplementation(async u => String(u).endsWith(down) && String(u).includes('/alerts')
                ? { ok: false, status: 503, json: async () => ({}) } : usual(u));
            await expect(check()).rejects.toThrow('503');
            global.fetch.mockImplementation(usual);
        }
    });

    test('a sea-only place still gets alerts issued later', async () => {
        state.landZones = [];
        await pressAlerts('Marsh Harbour, Bahamas', [26.54, -77.06]);
        Object.keys(window.__t.alertsCache).forEach(k => delete window.__t.alertsCache[k]);
        state.alertsFor = () => [{ properties: { event: 'Gale Warning', severity: 'Severe' } }];
        const alerts = await window.__t.fetchWeatherAlerts('Marsh Harbour, Bahamas', 26.54, -77.06);
        expect(alerts.map(a => a.event)).toEqual(['Gale Warning']);
    });

    test('a failed land check is "couldn\'t check"', async () => {
        nwsAnswers(reply(503, {}), 'api.weather.gov/zones');
        expect(await pressAlerts('Marsh Harbour, Bahamas', [26.54, -77.06])).toMatch(/^Couldn't check alerts/);
    });

    test('a US place whose name has no country is still checked', async () => {
        expect(await pressAlerts('Cabin', [43.07, -89.38])).toBe('No active weather alerts for Cabin');
    });

    test('a failed check is not remembered: the next one can succeed', async () => {
        const { fetchWeatherAlerts } = window.__t;
        nwsAnswers(reply(503, {}));
        await expect(fetchWeatherAlerts(MONONA, 43.07, -89.38)).rejects.toThrow();
        nwsAnswers(reply(200, { features: [] }));
        await expect(fetchWeatherAlerts(MONONA, 43.07, -89.38)).resolves.toEqual([]);
    });

    test.each(['flat', 'table', 'list'])('a failed check in %s view leaves no unhandled error', async view => {
        nwsAnswers(reply(503, {}));
        const unhandled = jest.fn();
        process.on('unhandledRejection', unhandled);
        window.__t.cities[MONONA] = [43.07, -89.38];
        window.__t.switchView(view);
        await until(() => global.fetch.mock.calls.some(([u]) => String(u).includes('point=43.07,-89.38')));
        await new Promise(resolve => setTimeout(resolve, 50));
        process.off('unhandledRejection', unhandled);
        expect(unhandled).not.toHaveBeenCalled();
        expect(document.querySelector('.alert-badge')).toBeNull();
    });
});
