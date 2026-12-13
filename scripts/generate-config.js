// Build script Vercel: generate config.js dari environment variables.
// config.js sengaja tidak di-commit (lihat .gitignore), jadi saat deploy
// file ini dibuat otomatis. Nilai fallback = konfigurasi produksi yang
// bersifat publik (publishable key + OneSignal App ID).
//
// Env vars opsional untuk override (set di Vercel Dashboard > Settings):
//   VITE_SUPABASE_URL, VITE_SUPABASE_KEY, VITE_ONESIGNAL_ID

const fs = require('fs');

const values = {
  supabaseUrl: process.env.VITE_SUPABASE_URL || 'https://rnrbqkpiqpwfpkhwnjym.supabase.co',
  supabaseKey: process.env.VITE_SUPABASE_KEY || 'sb_publishable_YIBbvK1YNrO6MH-KFT2jQg_WCN6OWsj',
  oneSignalAppId: process.env.VITE_ONESIGNAL_ID || 'bde41396-134d-40e4-bb1c-d51fe967ea5a',
};

const content = `window.ECUTI_CONFIG = {
  supabaseUrl: '${values.supabaseUrl}',
  supabaseKey: '${values.supabaseKey}',
  oneSignalAppId: '${values.oneSignalAppId}'
};
`;

fs.writeFileSync('config.js', content);
console.log('[generate-config] config.js dibuat dari environment variables (fallback: nilai produksi publik).');