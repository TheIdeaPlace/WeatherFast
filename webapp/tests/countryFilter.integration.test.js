/**
 * The Add City Country filter: each country sends its own ISO code. Missing
 * ones used to be guessed from the name's first two letters, so the Bahamas
 * searched Bosnia and Herzegovina ("ba").
 */

import { loadApp, until, $, read } from './helpers/loadApp';

// Where the browser's English name differs from the one in our data
const OTHER_NAMES = {
    'Bosnia and Herzegovina': 'Bosnia & Herzegovina', 'Czech Republic': 'Czechia',
    'Democratic Republic of the Congo': 'Congo - Kinshasa', 'Myanmar': 'Myanmar (Burma)',
    'Republic of the Congo': 'Congo - Brazzaville', 'Saint Lucia': 'St. Lucia',
    'São Tomé and Príncipe': 'São Tomé & Príncipe', 'Trinidad and Tobago': 'Trinidad & Tobago',
    'Turkey': 'Türkiye'
};

describe('Country filter', () => {
    let options;
    beforeAll(async () => {
        loadApp();
        await until(() => $('country-select').options.length > 1);
        options = [...$('country-select').options].slice(1);
    });

    test('lists every country in the data but Antarctica, which the search can\'t filter by', () => {
        const countries = Object.keys(JSON.parse(read('international-cities-cached.json'))).sort()
            .filter(name => name !== 'Antarctica');
        expect(options.map(o => o.textContent)).toEqual(countries);
    });

    test('no two countries share a code', () => {
        const codes = options.map(o => o.value);
        expect(codes.filter((c, i) => codes.indexOf(c) !== i)).toEqual([]);
    });

    test('each code is that country\'s', () => {
        const region = new Intl.DisplayNames(['en'], { type: 'region' });
        const plain = s => s.normalize('NFC').replace(/’/g, "'");
        const wrong = options
            .map(o => [o.textContent, o.value, region.of(o.value.toUpperCase())])
            .filter(([name, , actual]) => plain(actual) !== plain(name) && plain(actual) !== OTHER_NAMES[name]);
        expect(wrong).toEqual([]);
    });

    test('a search with a country chosen is limited to that country', async () => {
        $('city-input').value = 'Nassau';
        $('country-select').value = options.find(o => o.textContent === 'Bahamas').value;
        $('add-city-form').dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
        const search = () => global.fetch.mock.calls.map(([u]) => String(u)).find(u => u.includes('q=Nassau'));
        await until(search);
        expect(new URL(search()).searchParams.get('countrycodes')).toBe('bs');
    });
});
