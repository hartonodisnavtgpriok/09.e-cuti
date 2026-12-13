const url = Deno.env.get('SUPABASE_URL');
const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');

// Origin yang diizinkan: aplikasi produksi + development lokal (localhost/127.0.0.1 port bebas)
const ALLOWED_ORIGINS = ['https://09e-cuti-disnav.vercel.app'];

function isAllowedOrigin(origin: string | null): boolean {
  if (!origin) return false;
  return ALLOWED_ORIGINS.includes(origin) || /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin);
}

function corsHeaders(request: Request): Record<string, string> {
  const origin = request.headers.get('origin');
  return {
    'Access-Control-Allow-Origin': isAllowedOrigin(origin) ? (origin as string) : ALLOWED_ORIGINS[0],
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Cache-Control': 'no-store',
    'Content-Type': 'application/json',
  };
}

function respond(request: Request, status: number, body: object) {
  return new Response(JSON.stringify(body), { status, headers: corsHeaders(request) });
}

Deno.serve(async (request: Request) => {
  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: corsHeaders(request) });
  if (request.method !== 'POST') return respond(request, 405, { error: 'Method tidak diizinkan.' });
  if (!url || !anonKey || !serviceKey) {
    console.error('Konfigurasi login NIP tidak tersedia.');
    return respond(request, 503, { error: 'Login NIP tidak tersedia.' });
  }

  let input: unknown;
  try {
    input = await request.json();
  } catch {
    return respond(request, 400, { error: 'Permintaan tidak valid.' });
  }
  if (!input || typeof input !== 'object' || !('nip' in input) || !('password' in input) ||
      typeof input.nip !== 'string' || !/^\d{8,32}$/.test(input.nip) ||
      typeof input.password !== 'string' || !input.password || input.password.length > 1024) {
    return respond(request, 400, { error: 'Permintaan tidak valid.' });
  }

  try {
    const lookup = await fetch(`${url}/rest/v1/rpc/nip_login_resolve`, {
      method: 'POST',
      headers: {
        apikey: serviceKey,
        Authorization: `Bearer ${serviceKey}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ p_nip: input.nip }),
    });
    if (!lookup.ok) {
      console.error('Pemeriksaan login NIP gagal:', lookup.status);
      return respond(request, 503, { error: 'Login NIP tidak tersedia.' });
    }
    const resolved = await lookup.json();
    if (!resolved.allowed) return respond(request, 429, { error: 'Terlalu banyak percobaan.' });

    const auth = await fetch(`${url}/auth/v1/token?grant_type=password`, {
      method: 'POST',
      headers: { apikey: anonKey, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        email: resolved.email || 'not-linked@invalid.invalid',
        password: input.password,
      }),
    });
    if (!auth.ok) {
      if (auth.status !== 400 && auth.status !== 401 && auth.status !== 422 && auth.status !== 429) {
        console.error('Supabase Auth tidak tersedia:', auth.status);
        return respond(request, 503, { error: 'Login NIP tidak tersedia.' });
      }
      return respond(request, 401, { error: 'NIP atau kata sandi tidak sesuai.' });
    }
    const session = await auth.json();
    if (!resolved.user_id || session.user?.id !== resolved.user_id ||
        !session.access_token || !session.refresh_token) {
      return respond(request, 401, { error: 'NIP atau kata sandi tidak sesuai.' });
    }
    return respond(request, 200, {
      access_token: session.access_token,
      refresh_token: session.refresh_token,
    });
  } catch (error) {
    console.error('Login NIP gagal:', error);
    return respond(request, 503, { error: 'Login NIP tidak tersedia.' });
  }
});
