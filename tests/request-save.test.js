const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const source = fs.readFileSync(require('node:path').join(__dirname, '..', 'App.js'), 'utf8');
const start = source.indexOf('  async function save(list) {');
const end = source.indexOf('  /* ---------- Sinkronisasi Supabase', start);
assert.ok(start !== -1 && end !== -1, 'save function not found');
const saveSource = source.slice(start, end);

function harness(initial, rpc) {
  const messages = [];
  const state = {
    supabaseClient: { rpc },
    supabaseInitError: '',
    requestsLoaded: true,
    requestWriteInFlight: false,
    reqCache: structuredClone(initial),
    load: () => structuredClone(initial).map(row => ({ ...row, normalized: true })),
    loadRequestsFromServer: async () => true,
    toast: message => messages.push(message),
    console: { error() {} },
  };
  vm.createContext(state);
  vm.runInContext(saveSource, state);
  return { state, messages };
}

test('save waits for confirmation, sends only changed rows, and prevents duplicate writes', async () => {
  let finish;
  const calls = [];
  const initial = [{ id: 'one', status: 'draft' }, { id: 'two', status: 'draft' }];
  const { state, messages } = harness(initial, (name, args) => {
    calls.push({ name, args: structuredClone(args) });
    return new Promise(resolve => { finish = resolve; });
  });
  const pending = state.save([
    { id: 'one', status: 'pending_direct', normalized: true },
    { id: 'two', status: 'draft', normalized: true },
  ]);
  let settled = false;
  pending.then(() => { settled = true; });
  await Promise.resolve();
  assert.equal(settled, false);
  assert.equal(await state.save([]), false);
  assert.match(messages[0], /masih berlangsung/);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].name, 'save_leave_request_changes');
  assert.deepEqual(calls[0].args.p_changes, [{
    id: 'one',
    data: { id: 'one', status: 'pending_direct', normalized: true },
    expected: { id: 'one', status: 'draft' },
  }]);
  assert.deepEqual(calls[0].args.p_deletes, []);
  finish({ error: null });
  assert.equal(await pending, true);
  assert.equal(state.requestWriteInFlight, false);
});

test('save reports failure without changing the cached record', async () => {
  const initial = [{ id: 'one', status: 'draft' }];
  const { state, messages } = harness(initial, async () => ({ error: { message: 'denied' } }));
  assert.equal(await state.save([{ id: 'one', status: 'pending_direct', normalized: true }]), false);
  assert.deepEqual(state.reqCache, initial);
  assert.match(messages[0], /gagal disimpan.*denied/);
  assert.equal(state.requestWriteInFlight, false);
});

test('sending a draft refreshes the supervisor NIP along with its route', async () => {
  const start = source.indexOf('  window.sendDraft = async function(id) {');
  const end = source.indexOf('\n  };', start);
  assert.ok(start !== -1 && end !== -1, 'sendDraft function not found');
  const draft = { id: 'one', status: 'draft', nip: 'employee', requestedBy: 'employee',
    signatureProvided: true, atasanNip: 'old-supervisor', type: 'Annual' };
  let saved;
  const profile = { nip: 'employee', n: 'Employee', j: '', unit: '', unitCode: 'S' };
  const context = {
    window: {}, load: () => [draft], activeUser: () => ({ nip: 'employee' }),
    applicantProfile: () => profile, testUser: null, testApplicant: null,
    nipKey: value => value, validateSubmission: () => ({
      ok: true, route: { first: 'New supervisor', firstPosition: '', second: '', secondPosition: '' }
    }),
    confirm: () => true, masaKerja: () => '', APPROVERS: [{ name: 'New supervisor', nip: 'new-supervisor' }],
    nipFromName: (name, list) => (list.find(person => person.name === name) || {}).nip || '',
    save: async list => { saved = structuredClone(list[0]); return true; },
    renderAll: () => {}, toast: () => {}, notifyByNip: () => {}, TYPE_LABEL: {}
  };
  vm.createContext(context);
  vm.runInContext(source.slice(start, end + '\n  };'.length), context);
  await context.window.sendDraft('one');
  assert.equal(saved.atasan, 'New supervisor');
  assert.equal(saved.atasanNip, 'new-supervisor');
  assert.equal(saved.status, 'pending_direct');
});
