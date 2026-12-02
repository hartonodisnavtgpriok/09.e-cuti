const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '..', 'App.js'), 'utf8');

function extract(startText, endText) {
  const start = source.indexOf(startText);
  const end = source.indexOf(endText, start);
  assert.ok(start !== -1 && end !== -1, `${startText} not found`);
  return source.slice(start, end);
}

function suggestions(user, testUser) {
  const hidden = new Set(['hidden']);
  const context = {
    nameIn: { value: 'tar' },
    sugg: {
      innerHTML: '',
      classList: { add: name => hidden.add(name), remove: name => hidden.delete(name) },
    },
    pickedName: '',
    sList: [],
    sIdx: -1,
    testUser,
    EMP: [
      { n: 'TARDI', nip: '123', j: '' },
      { n: 'TARNO', nip: '456', j: '' },
    ],
    activeUser: () => user,
    applicantProfile: actor => actor && actor.profile,
    esc: value => value,
    document: { getElementById: () => ({ value: '' }) },
  };
  vm.createContext(context);
  vm.runInContext(extract('  function showSugg() {', '  function hilite()'), context);
  context.showSugg();
  return { context, hidden };
}

test('normal and test-mode suggestions contain only the active identity', () => {
  const user = { profile: { n: 'TARDI', nip: '123', j: '' } };
  for (const testUser of [null, user]) {
    const { context, hidden } = suggestions(user, testUser);
    assert.equal(context.sList.length, 1);
    assert.equal(context.sList[0].n, 'TARDI');
    assert.match(context.sugg.innerHTML, /TARDI/);
    assert.doesNotMatch(context.sugg.innerHTML, /TARNO/);
    assert.equal(hidden.has('hidden'), false);
  }
});

test('suggestions remain hidden if there is no active applicant profile', () => {
  const { context, hidden } = suggestions(null, null);
  assert.equal(context.sList.length, 0);
  assert.equal(hidden.has('hidden'), true);
});

test('searching for another employee does not offer a match', () => {
  const user = { profile: { n: 'TARDI', nip: '123', j: '' } };
  const { context, hidden } = suggestions(user, user);
  context.nameIn.value = 'tarno';
  context.showSugg();
  assert.equal(context.sList.length, 0);
  assert.equal(hidden.has('hidden'), true);
});

test('selected applicant must match the active name and NIP', () => {
  const fields = { 'f-name': { value: 'TARDI' }, 'f-nip': { value: '123' } };
  const context = {
    document: { getElementById: id => fields[id] },
    nipKey: nip => String(nip || '').replace(/\s/g, ''),
  };
  vm.createContext(context);
  vm.runInContext(extract('  function isSelectedApplicant(profile) {', '  /* Form dikosongkan;'), context);
  const profile = { n: 'TARDI', nip: '123' };
  assert.equal(context.isSelectedApplicant(profile), true);
  fields['f-name'].value = 'TARNO';
  assert.equal(context.isSelectedApplicant(profile), false);
  fields['f-name'].value = 'TARDI';
  fields['f-nip'].value = '456';
  assert.equal(context.isSelectedApplicant(profile), false);
});

test('submission uses the active profile and rejects an unselected identity in test mode', () => {
  const profile = { n: 'TARDI', nip: '123' };
  const user = { profile };
  const context = {
    activeUser: () => user,
    testUser: user,
    applicantProfile: actor => actor.profile,
    isSelectedApplicant: () => false,
    collectFormData: () => ({}),
    validateSubmission: prof => ({ ok: true, prof }),
    inked: true,
    attachState: [],
  };
  vm.createContext(context);
  vm.runInContext(extract('  function validateForm(requireSig) {', '  function buildRequestObject('), context);
  assert.equal(context.validateForm(true).ok, false);
  context.isSelectedApplicant = () => true;
  assert.equal(context.validateForm(true).prof, profile);
});
