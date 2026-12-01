const test = require('node:test');
const assert = require('node:assert/strict');

test('login NIP verifies the linked account without exposing its email', async () => {
  let handler;
  globalThis.Deno = {
    env: { get: (name) => ({ SUPABASE_URL: 'https://supabase.test', SUPABASE_ANON_KEY: 'anon', SUPABASE_SERVICE_ROLE_KEY: 'service' })[name] },
    serve: (fn) => { handler = fn; },
  };
  await import('../supabase/functions/login-with-nip/index.ts');

  const request = (body) => new Request('https://function.test', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });
  const input = { nip: '123456789012345678', password: 'password' };
  let authCalls = 0;
  let lookupResult = { allowed: true, user_id: 'user-1', email: 'account@example.test' };
  let authResult = { access_token: 'access', refresh_token: 'refresh', user: { id: 'user-1' } };
  globalThis.fetch = async (url, options) => {
    if (url.includes('/rest/v1/')) {
      assert.equal(options.headers.Authorization, 'Bearer service');
      return Response.json(lookupResult);
    }
    authCalls++;
    return Response.json(authResult);
  };

  let response = await handler(request(input));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { access_token: 'access', refresh_token: 'refresh' });

  lookupResult = { allowed: true, user_id: null, email: null };
  response = await handler(request(input));
  assert.equal(response.status, 401);
  assert.equal((await response.text()).includes('account@example.test'), false);

  lookupResult = { allowed: true, user_id: 'user-1', email: 'account@example.test' };
  authResult = { access_token: 'access', refresh_token: 'refresh', user: { id: 'other-user' } };
  response = await handler(request(input));
  assert.equal(response.status, 401);

  const callsBeforeLimit = authCalls;
  lookupResult = { allowed: false };
  response = await handler(request(input));
  assert.equal(response.status, 429);
  assert.equal(authCalls, callsBeforeLimit);

  response = await handler(request({ nip: 'not-a-nip', password: 'password' }));
  assert.equal(response.status, 400);

  lookupResult = { allowed: true, user_id: 'user-1', email: 'account@example.test' };
  globalThis.fetch = async (url) => url.includes('/rest/v1/')
    ? Response.json(lookupResult)
    : Response.json({ error: 'invalid_grant' }, { status: 400 });
  response = await handler(request(input));
  assert.equal(response.status, 401);
  assert.equal((await response.text()).includes('account@example.test'), false);
});
