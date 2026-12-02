const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '..', 'App.js'), 'utf8');
const start = source.indexOf('  function renderApprover() {');
const end = source.indexOf('  function fullLetterNumber', start);
const helperStart = source.indexOf('  function isResolvedRejection');
const helperEnd = source.indexOf('  /* ---------- Renderers ---------- */', helperStart);
assert.ok(start !== -1 && end !== -1 && helperStart !== -1, 'renderApprover function not found');

function render(requests, profile) {
  const elements = {};
  const context = {
    activeUser: () => ({ role: 'approver', nip: '123' }),
    approverByNip: () => profile,
    load: () => requests.slice(),
    document: { getElementById: id => elements[id] || (elements[id] = {}) },
    esc: value => value,
    statCard: (label, count) => `${label}:${count};`,
    table: (headers, rows) => JSON.stringify(rows),
    periodCell: () => '',
    reasonCell: () => '',
    badge: row => row.status,
    btn: (action, id) => `${action}:${id};`,
    canExportExcel: () => false,
    empty: () => 'empty',
    TYPE_LABEL: {},
  };
  vm.createContext(context);
  vm.runInContext(source.slice(helperStart, helperEnd) + source.slice(start, end), context);
  context.renderApprover();
  return elements;
}

test('one pending panel contains only requests assigned to the approver with the correct actions', () => {
  const requests = [
    { id: 'first', name: 'First employee', status: 'pending_direct', firstApprover: 'Approver', createdAt: 1 },
    { id: 'second', name: 'Second employee', status: 'pending_next', secondApprover: 'Approver', createdAt: 3 },
    { id: 'other', name: 'Other employee', status: 'pending_direct', firstApprover: 'Other', secondApprover: 'Approver', createdAt: 2 },
    { id: 'other-second', name: 'Other second', status: 'pending_next', firstApprover: 'Approver', secondApprover: 'Other', createdAt: 4 },
  ];
  const elements = render(requests, { name: 'Approver', nip: '123', title: 'Title' });
  const rows = JSON.parse(elements['approver-pending'].innerHTML);
  assert.equal(rows.length, 2);
  assert.match(rows[0][0], /Second employee/);
  assert.match(rows[0][5], /second-approve:second;second-reject:second;/);
  assert.match(rows[1][0], /First employee/);
  assert.match(rows[1][5], /first-approve:first;first-reject:first;/);
  assert.match(elements['approver-stats'].innerHTML, /Menunggu Persetujuan:2;/);
});

test('missing approver identity does not show requests with empty approver names', () => {
  const elements = render([
    { id: 'unassigned', status: 'pending_direct', firstApprover: '', createdAt: 1 },
  ], null);
  assert.equal(elements['approver-pending'].innerHTML, 'empty');
  assert.match(elements['approver-stats'].innerHTML, /Menunggu Persetujuan:0;/);
});

test('a rejection disappears once the resubmitted request is approved at that stage', () => {
  const profile = { name: 'Approver', nip: '123', title: 'Title' };
  const rejected = { id: 'old', nip: '1', type: 'Annual', start: '2026-01-10', end: '2026-01-12', status: 'rejected',
    rejectedBy: 'Approver', rejectedStage: 'first', rejectedAt: 10, firstApprover: 'Approver', createdAt: 1 };
  const waiting = { id: 'new', nip: '1', type: 'Annual', start: '2026-02-11', end: '2026-02-13', status: 'pending_direct',
    firstApprover: 'Approver', createdAt: 20 };
  assert.match(render([rejected, waiting], profile)['approver-stats'].innerHTML, /Ditolak:1;/);
  const approved = Object.assign({}, waiting, { status: 'pending_next', firstApprovedAt: 30, firstApprovedBy: 'Approver' });
  assert.match(render([rejected, approved], profile)['approver-stats'].innerHTML, /Ditolak:0;/);
});

test('approver page has one expandable pending panel', () => {
  const html = fs.readFileSync(path.join(__dirname, '..', 'index.html'), 'utf8');
  const section = html.slice(html.indexOf('<section id="view-approver"'), html.indexOf('<!-- CORRESPONDENCE VIEW -->'));
  assert.equal((section.match(/aria-controls="approver-pending"/g) || []).length, 1);
  assert.match(section, /<span>Menunggu Persetujuan<\/span>/);
  assert.match(section, /id="approver-pending" class="hidden mt-4"/);
  assert.doesNotMatch(section, /approver-(first|second)-pending/);
});
