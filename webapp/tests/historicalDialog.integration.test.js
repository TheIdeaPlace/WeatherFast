/**
 * Historical Weather dialog, driven through the real index.html and app.js:
 * view switching, 30-day stepping, Previous/Next Year, and archive limits.
 */

const fs = require('fs');
const { axe } = require('jest-axe');
const path = require('path');

const ROOT = path.join(__dirname, '..');

// One archive response per requested range, with a row for every day in it
function archiveResponse(url) {
  const params = new URL(url).searchParams;
  const start = params.get('start_date');
  const end = params.get('end_date');
  const time = [];
  for (let d = new Date(`${start}T00:00:00Z`); d <= new Date(`${end}T00:00:00Z`); d.setUTCDate(d.getUTCDate() + 1)) {
    time.push(d.toISOString().slice(0, 10));
  }
  return {
    daily: {
      time,
      temperature_2m_max: time.map(() => 20),
      temperature_2m_min: time.map(() => 10),
      precipitation_sum: time.map(() => 0),
      weathercode: time.map(() => 0)
    }
  };
}

function archiveRequests() {
  return fetch.mock.calls
    .map(([url]) => String(url))
    .filter(url => url.includes('archive-api.open-meteo.com'))
    .map(url => {
      const params = new URL(url).searchParams;
      return { start: params.get('start_date'), end: params.get('end_date') };
    });
}

const flush = () => new Promise(resolve => setTimeout(resolve, 0));

async function settle() {
  for (let i = 0; i < 5; i++) await flush();
}

const byId = id => document.getElementById(id);
const disabled = id => byId(id).getAttribute('aria-disabled') === 'true';

async function chooseView(value) {
  const radio = document.querySelector(`input[name="hist-mode"][value="${value}"]`);
  radio.checked = true;
  radio.dispatchEvent(new Event('change', { bubbles: true }));
  await settle();
}

async function loadDate(iso) {
  byId('hist-date-input').value = iso;
  byId('hist-load-btn').click();
  await settle();
}

async function press(id) {
  fetch.mockClear();
  byId(id).click();
  await settle();
}

beforeAll(() => {
  const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  document.documentElement.innerHTML = html.replace(/<script[\s\S]*?<\/script>/g, '');

  fetch.mockImplementation(async (url) => {
    const target = String(url);
    if (target.includes('archive-api.open-meteo.com')) {
      return { ok: true, json: async () => archiveResponse(target) };
    }
    return { ok: true, json: async () => ([]) };
  });
  localStorage.getItem.mockReturnValue(null);

  // Load the scripts the way the page does, as classic scripts sharing one global scope
  // in the order index.html lists them
  for (const file of ['places.js', 'historical-dates.js', 'app.js']) {
    const script = document.createElement('script');
    script.textContent = fs.readFileSync(path.join(ROOT, file), 'utf8');
    document.body.appendChild(script);
  }
});

beforeEach(async () => {
  fetch.mockClear();
  window.showHistoricalWeather('Madison, Wisconsin, United States', 43.07, -89.38);
  await settle();
});

describe('Historical Weather dialog', () => {
  const today = () => window.HistoricalDates.todayISO();
  const year = () => window.HistoricalDates.yearOf(today());

  test('opens on the same day across 20 years', () => {
    expect(byId('historical-weather-dialog').hidden).toBe(false);
    expect(document.querySelector('input[name="hist-mode"]:checked').value).toBe('multiYear');
    expect(byId('hist-prev-btn').textContent).toContain('Previous 20 Years');
    expect(byId('hist-year-nav').hidden).toBe(true);
    // At most 20 single-day requests, none in the future
    const requests = archiveRequests();
    expect(requests.length).toBeGreaterThan(0);
    expect(requests.length).toBeLessThanOrEqual(20);
    requests.forEach(r => expect(r.end <= today()).toBe(true));
    expect(disabled('hist-next-btn')).toBe(true);
  });

  test('every view offers labeled controls', () => {
    const legend = document.querySelector('.historical-view-modes legend');
    expect(legend.textContent).toBe('View');
    expect(document.querySelector('label[for="hist-date-input"]').textContent).toBe('Date');
    ['singleDay', 'dailyBrowse', 'multiYear'].forEach(value => {
      expect(document.querySelector(`input[name="hist-mode"][value="${value}"]`).closest('label')).not.toBeNull();
    });
  });

  test('Browse Days loads 30 days and steps 30 days at a time', async () => {
    await chooseView('dailyBrowse');
    await loadDate(`${year() - 2}-03-01`);
    expect(archiveRequests().pop()).toEqual({ start: `${year() - 2}-03-01`, end: window.HistoricalDates.addDays(`${year() - 2}-03-01`, 29) });
    expect(byId('hist-prev-btn').textContent).toContain('Previous 30 Days');
    expect(byId('hist-year-nav').hidden).toBe(false);

    await press('hist-next-btn');
    const start = window.HistoricalDates.addDays(`${year() - 2}-03-01`, 30);
    expect(archiveRequests()).toEqual([{ start, end: window.HistoricalDates.addDays(start, 29) }]);
    expect(byId('hist-date-input').value).toBe(start);
  });

  test('Previous Year and Next Year keep the same 30 days', async () => {
    await chooseView('dailyBrowse');
    const start = `${year() - 3}-06-10`;
    await loadDate(start);

    await press('hist-prev-year-btn');
    expect(archiveRequests()).toEqual([{ start: `${year() - 4}-06-10`, end: `${year() - 4}-07-09` }]);
    expect(byId('historical-current-date').textContent).toBe(`June 10, ${year() - 4} to July 9, ${year() - 4}`);

    await press('hist-next-year-btn');
    await press('hist-next-year-btn');
    expect(archiveRequests()).toEqual([{ start: `${year() - 2}-06-10`, end: `${year() - 2}-07-09` }]);
    // The name is the visible label; the description says what it does
    expect(byId('hist-next-year-btn').hasAttribute('aria-label')).toBe(false);
    expect(byId('hist-next-year-btn').textContent).toBe('Next Year');
    const hintId = byId('hist-next-year-btn').getAttribute('aria-describedby');
    expect(byId(hintId).textContent).toBe('Shows the same 30 days a year later');
    const prevHint = byId('hist-prev-year-btn').getAttribute('aria-describedby');
    expect(byId(prevHint).textContent).toBe('Shows the same 30 days a year earlier');
  });

  test('the year descriptions stay the same after a jump and when a button becomes unavailable', async () => {
    await chooseView('dailyBrowse');
    const before = [byId('hist-prev-year-hint').textContent, byId('hist-next-year-hint').textContent];
    expect(before).toEqual(['Shows the same 30 days a year earlier', 'Shows the same 30 days a year later']);
    await press('hist-prev-year-btn');
    // Five days back: a year on is always in the future, even across Feb 29
    await loadDate(window.HistoricalDates.addDays(today(), -5));
    expect(disabled('hist-next-year-btn')).toBe(true);
    expect([byId('hist-prev-year-hint').textContent, byId('hist-next-year-hint').textContent]).toEqual(before);
  });

  test('a year jump from Feb 29 lands on Feb 28', async () => {
    await chooseView('dailyBrowse');
    await loadDate('2024-02-29');
    await press('hist-next-year-btn');
    expect(archiveRequests()[0].start).toBe('2025-02-28');
  });

  test('Next Year is unavailable when the range would start today or later', async () => {
    await chooseView('dailyBrowse');
    await loadDate(window.HistoricalDates.addYears(today(), -1));
    expect(disabled('hist-next-year-btn')).toBe(true);
    // An unavailable button keeps focus and does nothing
    await press('hist-next-year-btn');
    expect(archiveRequests()).toEqual([]);
  });

  test('browse ranges end by today', async () => {
    await chooseView('dailyBrowse');
    const start = window.HistoricalDates.addDays(today(), -10);
    await loadDate(start);
    expect(archiveRequests().pop()).toEqual({ start, end: today() });
    expect(disabled('hist-next-btn')).toBe(true);
  });

  test('Browse Days from today starts 29 days back so the range ends today', async () => {
    await chooseView('dailyBrowse');
    expect(byId('hist-date-input').value).toBe(window.HistoricalDates.addDays(today(), -29));
    expect(archiveRequests().pop()).toEqual({ start: window.HistoricalDates.addDays(today(), -29), end: today() });
  });

  test('Previous Year stops at the 1940 archive start', async () => {
    await chooseView('dailyBrowse');
    await loadDate('1940-01-20');
    expect(disabled('hist-prev-year-btn')).toBe(true);
    expect(disabled('hist-prev-btn')).toBe(true);
  });

  test('Single Day steps one day and stops at today', async () => {
    await chooseView('singleDay');
    expect(byId('hist-prev-btn').textContent).toContain('Previous Day');
    expect(byId('hist-year-nav').hidden).toBe(true);
    expect(disabled('hist-next-btn')).toBe(true);

    await press('hist-prev-btn');
    const yesterday = window.HistoricalDates.addDays(today(), -1);
    expect(archiveRequests()).toEqual([{ start: yesterday, end: yesterday }]);
    expect(disabled('hist-next-btn')).toBe(false);
  });

  test('Same Day Across Years shifts the window by 20 years', async () => {
    await press('hist-prev-btn');
    const years = archiveRequests().map(r => Number(r.start.slice(0, 4)));
    expect(Math.max(...years)).toBe(year() - 20);
    expect(Math.min(...years)).toBe(year() - 39);
    expect(disabled('hist-next-btn')).toBe(false);
  });

  test('rejects a date outside the archive', async () => {
    await chooseView('dailyBrowse');
    fetch.mockClear();
    byId('hist-date-input').value = '1939-12-31';
    byId('hist-load-btn').click();
    await settle();
    expect(archiveRequests()).toEqual([]);
  });

  test.each(['multiYear', 'dailyBrowse', 'singleDay'])('has no axe violations in the %s view', async (view) => {
    if (view !== 'multiYear') await chooseView(view);
    const results = await axe(byId('historical-weather-dialog'));
    expect(results).toHaveNoViolations();
  });

  test('Feb 29 across years uses Feb 28 in non-leap years and says so', async () => {
    await chooseView('singleDay');
    await loadDate('2024-02-29');
    await chooseView('multiYear');
    const starts = archiveRequests().map(r => r.start);
    expect(starts).toContain('2024-02-29');
    expect(starts).toContain('2023-02-28');
    expect(starts).not.toContain('2023-02-29');
    expect(byId('historical-data-container').textContent).toContain('2023 (February 28)');
  });
});

describe('Historical Weather loading and speech', () => {
  const realFetch = () => fetch.getMockImplementation();
  let normalFetch;
  let announce;

  beforeAll(() => { normalFetch = realFetch(); });

  beforeEach(() => {
    announce = jest.fn();
    window.announceToScreenReader = announce;
  });

  afterEach(() => {
    if (Math.random.mockRestore) Math.random.mockRestore();
    fetch.mockImplementation(normalFetch);
    window.switchView('flat');
  });

  // Holds every archive response until release() is called
  function deferArchive() {
    const pending = [];
    fetch.mockImplementation((url) => new Promise(resolve => {
      pending.push(() => resolve({ ok: true, json: async () => archiveResponse(String(url)) }));
    }));
    return { release: () => pending.splice(0).forEach(fn => fn()) };
  }

  test('one announcement per load, saying what is shown', async () => {
    await chooseView('dailyBrowse');
    announce.mockClear();
    await press('hist-prev-year-btn');
    const spoken = announce.mock.calls.map(c => c[0]);
    expect(spoken).toHaveLength(1);
    expect(spoken[0]).toMatch(/ to .*\. 30 days loaded\.$/);
  });

  test('busy while loading, then not', async () => {
    const archive = deferArchive();
    await chooseView('dailyBrowse');
    expect(byId('historical-data-container').getAttribute('aria-busy')).toBe('true');
    archive.release();
    await settle();
    expect(byId('historical-data-container').hasAttribute('aria-busy')).toBe(false);
  });

  test('a superseded load is ignored', async () => {
    await chooseView('dailyBrowse');
    const archive = deferArchive();
    byId('hist-prev-year-btn').click();          // first load, left waiting
    const first = byId('historical-current-date').textContent;
    fetch.mockImplementation(normalFetch);
    await press('hist-prev-year-btn');            // second load finishes
    const shown = byId('historical-data-container').textContent;
    announce.mockClear();
    archive.release();                            // the first one finishes late
    await settle();
    expect(byId('historical-data-container').textContent).toBe(shown);
    expect(byId('historical-current-date').textContent).not.toBe(first);
    expect(announce).not.toHaveBeenCalled();
  });

  test('a load that finishes after Close is ignored', async () => {
    const archive = deferArchive();
    await chooseView('dailyBrowse');
    byId('close-historical-weather-btn').click();
    announce.mockClear();
    archive.release();
    await settle();
    expect(byId('historical-weather-dialog').hidden).toBe(true);
    expect(announce).not.toHaveBeenCalled();
    expect(byId('historical-data-container').textContent).toContain('Loading');
  });

  test('a failed load shows an alert, and no list box', async () => {
    window.switchView('list');
    window.showHistoricalWeather('Madison, Wisconsin, United States', 43.07, -89.38);
    await settle();
    expect(byId('historical-data-container').getAttribute('role')).toBe('listbox');

    fetch.mockImplementation(async () => { throw new TypeError('Failed to fetch'); });
    await chooseView('dailyBrowse');
    const container = byId('historical-data-container');
    const alert = container.querySelector('[role="alert"]');
    expect(alert.textContent).toBe("Couldn't load the historical weather. Check your connection, then try again.");
    expect(container.hasAttribute('role')).toBe(false);
    expect(container.hasAttribute('tabindex')).toBe(false);
    expect(container.hasAttribute('aria-activedescendant')).toBe(false);
  });

  test('offline, Same Day Across Years shows the connection error, not "no data"', async () => {
    fetch.mockImplementation(async () => { throw new TypeError('Failed to fetch'); });
    window.showHistoricalWeather('Madison, Wisconsin, United States', 43.07, -89.38);
    await settle();
    expect(byId('historical-data-container').querySelector('[role="alert"]')).not.toBeNull();
  });

  test('some years failing and the rest empty is still a connection error', async () => {
    let n = 0;
    fetch.mockImplementation(async () => {
      if (n++ % 2) throw new TypeError('Failed to fetch');
      return { ok: true, json: async () => ({ daily: { time: [] } }) };
    });
    window.showHistoricalWeather('Madison, Wisconsin, United States', 43.07, -89.38);
    await settle();
    expect(byId('historical-data-container').querySelector('[role="alert"]')).not.toBeNull();
  });

  test('the results are not a list box while a load is running', async () => {
    window.switchView('list');
    window.showHistoricalWeather('Madison, Wisconsin, United States', 43.07, -89.38);
    await settle();
    expect(byId('historical-data-container').getAttribute('role')).toBe('listbox');
    const archive = deferArchive();
    await chooseView('dailyBrowse');
    expect(byId('historical-data-container').hasAttribute('role')).toBe(false);
    archive.release();
    await settle();
    expect(byId('historical-data-container').getAttribute('role')).toBe('listbox');
  });

  test('a date outside the archive names the last date it has', async () => {
    byId('hist-date-input').value = '1939-12-31';
    byId('hist-load-btn').click();
    await settle();
    expect(announce).toHaveBeenCalledWith(
      `Choose a date from January 1, 1940 through ${window.HistoricalDates.formatLong(window.HistoricalDates.todayISO())}.`);
  });

  test('the year descriptions are not read as text of their own', () => {
    expect(byId('hist-prev-year-hint').hidden).toBe(true);
    expect(byId('hist-next-year-hint').hidden).toBe(true);
  });

  // A fetch mock that records how many archive requests overlap and how often
  // each date is asked for; respond(start, attempt, target) gives the answer.
  // The retry jitter is fixed at none, so the waits below are exact.
  function trackingArchive(respond) {
    jest.spyOn(Math, 'random').mockReturnValue(0);
    const stats = { inFlight: 0, most: 0, tries: {} };
    fetch.mockImplementation(async (url) => {
      const target = String(url);
      const start = new URL(target).searchParams.get('start_date');
      stats.tries[start] = (stats.tries[start] || 0) + 1;
      stats.inFlight++;
      stats.most = Math.max(stats.most, stats.inFlight);
      await new Promise(r => setTimeout(r, 5));
      stats.inFlight--;
      return respond(start, stats.tries[start], target);
    });
    return stats;
  }
  const ok = target => ({ ok: true, json: async () => archiveResponse(target) });
  const refused = status => ({ ok: false, status, json: async () => ({}) });
  const cardYears = () => [...byId('historical-data-container').querySelectorAll('.historical-card h3')]
    .map(h => Number(h.textContent.slice(0, 4)));
  const wait = ms => new Promise(r => setTimeout(r, ms));
  const year = () => window.HistoricalDates.yearOf(window.HistoricalDates.todayISO());

  test('Same Day Across Years runs four requests at a time and retries ones the server turns away', async () => {
    // Every date is refused once, as Open-Meteo did with twenty at once
    const stats = trackingArchive((start, attempt, target) => attempt === 1 ? refused(429) : ok(target));
    window.showHistoricalWeather('Madison, Wisconsin, United States', 43.07, -89.38);
    await wait(3500);
    await settle();
    expect(stats.most).toBe(4);
    expect(Object.values(stats.tries).every(n => n === 2)).toBe(true);
    // Every year is shown, newest first; none silently dropped
    const years = cardYears();
    expect(years).toHaveLength(Object.keys(stats.tries).length);
    expect(years).toEqual([...years].sort((a, b) => b - a));
    expect(document.querySelector('.historical-missing-note')).toBeNull();
  }, 10000);

  test('a server error is retried; a bad request is not', async () => {
    const stats = trackingArchive((start, attempt, target) => {
      if (start.startsWith(String(year() - 1))) return attempt === 1 ? refused(503) : ok(target);
      if (start.startsWith(String(year() - 2))) return refused(400);
      return ok(target);
    });
    window.showHistoricalWeather('Madison, Wisconsin, United States', 43.07, -89.38);
    await wait(1500);
    await settle();
    const tries = date => Object.entries(stats.tries).find(([d]) => d.startsWith(String(date)))[1];
    expect(tries(year() - 1)).toBe(2);
    expect(tries(year() - 2)).toBe(1);
  }, 10000);

  test('a year that still fails after retrying is said, on screen and out loud', async () => {
    trackingArchive((start, attempt, target) =>
      start.startsWith(String(year() - 3)) ? refused(429) : ok(target));
    window.showHistoricalWeather('Madison, Wisconsin, United States', 43.07, -89.38);
    await wait(3000);
    await settle();
    expect(cardYears()).not.toContain(year() - 3);
    const note = document.querySelector('.historical-missing-note');
    // Names the year, so nobody has to read twenty rows to find the gap
    expect(note.textContent).toBe(`Couldn't load ${year() - 3}.`);
    // Outside the results, so List view's list box holds only options
    expect(byId('historical-data-container').contains(note)).toBe(false);
    const spoken = announce.mock.calls.map(c => c[0]).pop();
    expect(spoken.endsWith(`years loaded. Couldn't load ${year() - 3}.`)).toBe(true);
    // The next load clears it
    trackingArchive((start, attempt, target) => ok(target));
    await press('hist-prev-btn');
    await wait(200);
    await settle();
    expect(document.querySelector('.historical-missing-note')).toBeNull();
  }, 10000);

  test('closing the dialog stops the requests and retries still to come', async () => {
    const stats = trackingArchive(() => refused(429));
    window.showHistoricalWeather('Madison, Wisconsin, United States', 43.07, -89.38);
    await wait(20);
    byId('close-historical-weather-btn').click();
    const sent = Object.values(stats.tries).reduce((a, b) => a + b, 0);
    await wait(2500);
    await settle();
    const after = Object.values(stats.tries).reduce((a, b) => a + b, 0);
    // Only requests already on the wire finish; no new dates, no retries
    expect(after - sent).toBeLessThanOrEqual(4);
    expect(Object.keys(stats.tries).length).toBeLessThan(20);
  }, 10000);

  test('offline fails at once, one request per year, without retrying', async () => {
    fetch.mockImplementation(async () => { throw new TypeError('Failed to fetch'); });
    fetch.mockClear();
    window.showHistoricalWeather('Madison, Wisconsin, United States', 43.07, -89.38);
    await settle();
    await settle();
    expect(byId('historical-data-container').querySelector('[role="alert"]')).not.toBeNull();
    const starts = fetch.mock.calls.map(([u]) => new URL(String(u)).searchParams.get('start_date'));
    expect(new Set(starts).size).toBe(starts.length);
    expect(starts.length).toBe(window.HistoricalDates.yearWindow(year()).length);
  });

  test('an empty result names what was asked for', async () => {
    fetch.mockImplementation(async () => ({ ok: true, json: async () => ({ daily: { time: [] } }) }));
    await chooseView('dailyBrowse');
    const text = byId('historical-data-container').textContent;
    expect(text).toMatch(/^No historical data for .+ to .+\.$/);
    expect(announce).toHaveBeenCalledWith(text);
  });

  test('List view: arrows move one row, with nothing announced, after several pages', async () => {
    window.switchView('list');
    window.showHistoricalWeather('Madison, Wisconsin, United States', 43.07, -89.38);
    await settle();
    await chooseView('dailyBrowse');
    await press('hist-prev-year-btn');
    await press('hist-prev-year-btn');
    const list = byId('historical-data-container');
    expect(list.getAttribute('role')).toBe('listbox');
    expect(list.getAttribute('aria-label')).toBe('Historical weather by day');
    announce.mockClear();
    list.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowDown', bubbles: true }));
    expect(list.getAttribute('aria-activedescendant')).toBe('hist-list-item-1');
    expect(list.querySelectorAll('[aria-selected="true"]')).toHaveLength(1);
    expect(announce).not.toHaveBeenCalled();
    // Options are named by their own text
    expect(byId('hist-list-item-1').hasAttribute('aria-label')).toBe(false);
  });
});
