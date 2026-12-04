const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '..', 'App.js'), 'utf8');
const start = source.indexOf('  var calendarMonth =');
const end = source.indexOf("  document.getElementById('calendar-prev').addEventListener", start);
assert.ok(start !== -1 && end !== -1);

function setup() {
  const elements = {};
  const context = {
    document: { getElementById(id) {
      return elements[id] || (elements[id] = {
        value: id === 'calendar-filter' ? 'all' : '',
        classList: { toggle() {}, add() {}, remove() {} },
      });
    } },
    TYPE_LABEL: { Annual: 'Tahunan' },
    esc: s => String(s).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c])),
    fmtDate: s => s,
    isAdmin1: () => false,
    testUser: null,
    Date,
    console,
  };
  vm.createContext(context);
  vm.runInContext(source.slice(start, end), context);
  context.calendarMonth = new Date(2026, 2, 1);
  context.calendarHolidays = [{ id: 1, holiday_date: '2026-03-21', name: 'Idulfitri', kind: 'national' }];
  context.calendarEntries = [
    { name: '<Pegawai>', unit: 'Unit A', leave_type: 'Annual', start_date: '2026-03-20', end_date: '2026-04-02', is_mine: false, same_unit: true },
    { name: 'Saya', unit: 'Unit A', leave_type: 'Annual', start_date: '2026-03-21', end_date: '2026-03-21', is_mine: true, same_unit: true },
    { name: 'Lain', unit: 'Unit B', leave_type: 'Annual', start_date: '2026-03-21', end_date: '2026-03-21', is_mine: false, same_unit: false },
  ];
  context.calendarSelected = '2026-03-21';
  context.document.getElementById('calendar-filter');
  return { context, elements };
}

test('calendar combines three dots and shows escaped details through inclusive end date', () => {
  const { context, elements } = setup();
  context.renderCalendar();
  const day = elements['calendar-grid'].innerHTML.match(/<button[^>]*data-calendar-date="2026-03-21"[\s\S]*?<\/button>/)[0];
  assert.match(day, /bg-red-600/);
  assert.match(day, /bg-yellow-500/);
  assert.match(day, /bg-blue-600/);
  assert.match(elements['calendar-detail'].innerHTML, /&lt;Pegawai&gt;.*Unit A/);
  assert.match(elements['calendar-detail'].innerHTML, /sampai 2026-04-02/);
  assert.equal(context.calendarEntriesOn('2026-04-02').length, 1);
  assert.equal(context.calendarEntriesOn('2026-04-03').length, 0);
});

test('filters restrict employee entries while keeping holidays visible', () => {
  const { context, elements } = setup();
  elements['calendar-filter'].value = 'unit';
  context.renderCalendar();
  assert.doesNotMatch(elements['calendar-detail'].innerHTML, /Unit B/);
  elements['calendar-filter'].value = 'mine';
  context.renderCalendar();
  assert.match(elements['calendar-detail'].innerHTML, /Saya/);
  assert.doesNotMatch(elements['calendar-detail'].innerHTML, /Pegawai/);
  assert.match(elements['calendar-detail'].innerHTML, /Idulfitri/);
  const day = elements['calendar-grid'].innerHTML.match(/<button[^>]*data-calendar-date="2026-03-21"[\s\S]*?<\/button>/)[0];
  assert.match(day, /bg-red-600/);
  assert.match(day, /bg-blue-600/);
  assert.doesNotMatch(day, /bg-yellow-500/);
});

test('month grid uses local calendar dates across year and leap-day boundaries', () => {
  const { context, elements } = setup();
  context.calendarMonth = new Date(2028, 1, 1);
  context.renderCalendar();
  assert.match(elements['calendar-grid'].innerHTML, /data-calendar-date="2028-02-29"/);
  assert.doesNotMatch(elements['calendar-grid'].innerHTML, /data-calendar-date="2028-02-30"/);
  assert.equal(context.calendarDate(2027, 0, 1), '2027-01-01');
});
