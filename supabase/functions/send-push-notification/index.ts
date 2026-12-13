// Edge Function: send-push-notification
// Mengirim push notification ke pengguna tertentu melalui OneSignal REST API.
// Dipanggil oleh klien setelah status pengajuan cuti berubah.
//
// Secret yang diperlukan (set via `supabase secrets set`):
//   ONESIGNAL_APP_ID      -> App ID OneSignal
//   ONESIGNAL_REST_API_KEY -> REST API Key OneSignal (bukan App ID!)
//
// Payload POST (JSON):
//   {
//     "external_id": "<supabase_auth_user_id>",   // target penerima
//     "title":       "Judul notifikasi",
//     "body":        "Isi notifikasi",
//     "url":         "https://... (opsional)"     // dibuka saat notifikasi diklik
//   }

const ONESIGNAL_APP_ID = Deno.env.get('ONESIGNAL_APP_ID');
const ONESIGNAL_REST_API_KEY = Deno.env.get('ONESIGNAL_REST_API_KEY');
const APP_URL = 'https://09e-cuti-disnav.vercel.app/';

// Origin yang diizinkan: aplikasi produksi + development lokal (localhost/127.0.0.1 port bebas)
const ALLOWED_ORIGINS = ['https://09e-cuti-disnav.vercel.app'];

function isAllowedOrigin(origin: string | null): boolean {
  if (!origin) return false;
  return ALLOWED_ORIGINS.includes(origin) || /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin);
}

function corsHeaders(req: Request): Record<string, string> {
  const origin = req.headers.get('origin');
  return {
    'Access-Control-Allow-Origin': isAllowedOrigin(origin) ? (origin as string) : ALLOWED_ORIGINS[0],
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
  };
}

Deno.serve(async (req) => {
  // Preflight CORS
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders(req) });
  }

  if (req.method !== 'POST') {
    return new Response(JSON.stringify({ error: 'Method tidak diizinkan.' }), {
      status: 405,
      headers: { ...corsHeaders(req), 'Content-Type': 'application/json' },
    });
  }

  if (!ONESIGNAL_APP_ID || !ONESIGNAL_REST_API_KEY) {
    console.error('OneSignal belum dikonfigurasi. Set ONESIGNAL_APP_ID dan ONESIGNAL_REST_API_KEY.');
    return new Response(JSON.stringify({ error: 'Konfigurasi OneSignal belum diatur di server.' }), {
      status: 500,
      headers: { ...corsHeaders(req), 'Content-Type': 'application/json' },
    });
  }

  let payload: { external_id?: string; title?: string; body?: string; url?: string };
  try {
    payload = await req.json();
  } catch {
    return new Response(JSON.stringify({ error: 'Payload JSON tidak valid.' }), {
      status: 400,
      headers: { ...corsHeaders(req), 'Content-Type': 'application/json' },
    });
  }

  const { external_id, title, body } = payload;
  if (!external_id || !body || typeof body !== 'string' || body.length > 300 ||
      (title !== undefined && (typeof title !== 'string' || title.length > 100))) {
    return new Response(JSON.stringify({ error: 'external_id dan body wajib diisi.' }), {
      status: 400,
      headers: { ...corsHeaders(req), 'Content-Type': 'application/json' },
    });
  }

  // Penerima harus terkait dengan pengajuan yang dapat dilihat pengirim (dicek lewat RLS pengirim).
  const authz = await fetch(`${Deno.env.get('SUPABASE_URL')}/rest/v1/rpc/can_notify_user`, {
    method: 'POST',
    headers: {
      apikey: Deno.env.get('SUPABASE_ANON_KEY') ?? '',
      Authorization: req.headers.get('Authorization') ?? '',
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({ p_target: external_id }),
  });
  if (!authz.ok || (await authz.json()) !== true) {
    return new Response(JSON.stringify({ error: 'Tidak diizinkan mengirim notifikasi ke penerima ini.' }), {
      status: 403,
      headers: { ...corsHeaders(req), 'Content-Type': 'application/json' },
    });
  }

  const oneSignalPayload: Record<string, unknown> = {
    app_id: ONESIGNAL_APP_ID,
    include_aliases: { external_id: [external_id] },
    target_channel: 'push',
    contents: { en: body },
    url: APP_URL,
  };

  if (title) oneSignalPayload.headings = { en: title };

  try {
    const res = await fetch('https://api.onesignal.com/notifications', {
      method: 'POST',
      headers: {
        Authorization: `Key ${ONESIGNAL_REST_API_KEY}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(oneSignalPayload),
    });

    const text = await res.text();
    if (!res.ok) {
      console.error('OneSignal gagal:', res.status, text);
      return new Response(
        JSON.stringify({ error: 'OneSignal menolak permintaan.', status: res.status, detail: text }),
        { status: res.status, headers: { ...corsHeaders(req), 'Content-Type': 'application/json' } }
      );
    }

    let data: unknown;
    try { data = JSON.parse(text); } catch { data = text; }

    return new Response(JSON.stringify({ ok: true, data }), {
      status: 200,
      headers: { ...corsHeaders(req), 'Content-Type': 'application/json' },
    });
  } catch (err) {
    console.error('Gagal memanggil OneSignal:', err);
    return new Response(JSON.stringify({ error: 'Gagal menghubungi OneSignal.' }), {
      status: 502,
      headers: { ...corsHeaders(req), 'Content-Type': 'application/json' },
    });
  }
});
