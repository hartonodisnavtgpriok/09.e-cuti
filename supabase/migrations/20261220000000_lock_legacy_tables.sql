-- 20261220000000_lock_legacy_tables.sql
-- Keamanan: tabel legacy yang sudah tidak dipakai aplikasi (App.js hanya memakai
-- leave_requests, employees, staff_members, unit_heads, app_settings,
-- leave_balances, employee_links, calendar_holidays, one_signal_users, dll).
--
-- Temuan audit 2026-12-20:
--  1. public.profiles bisa dibaca anonim (nama, NIP, jabatan, role) -> CWE-200/305
--  2. public.profiles bisa ditulis anonim (policy INSERT lolos tanpa login) -> CWE-732
--     Tabel public.pengajuan_cuti dan public.cuti juga warisan versi lama.
--
-- Perbaikan: aktifkan RLS, buang semua policy lama yang longgar,
-- sisakan baca-only untuk user terautentikasi. Tulis/hapus hanya lewat
-- service_role (Edge Function / dashboard). Idempoten: aman dijalankan ulang.

DO $$
DECLARE
  tbl text;
  pol record;
BEGIN
  FOREACH tbl IN ARRAY ARRAY['profiles', 'pengajuan_cuti', 'cuti']
  LOOP
    -- Pastikan tabel ada sebelum menyentuhnya.
    IF NOT EXISTS (
      SELECT 1 FROM pg_tables
      WHERE schemaname = 'public' AND tablename = tbl
    ) THEN
      CONTINUE;
    END IF;

    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);

    -- Buang SEMUA policy yang ada (termasuk policy anon yang longgar).
    FOR pol IN
      SELECT policyname
      FROM pg_policies
      WHERE schemaname = 'public' AND tablename = tbl
    LOOP
      EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, tbl);
    END LOOP;

    -- Baca-only untuk user terautentikasi; anon tidak bisa apa-apa.
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (true)',
      tbl || '_auth_read',
      tbl
    );
  END LOOP;
END
$$;

-- Opsional (belum dijalankan): jika yakin data lama tidak dibutuhkan,
-- hapus tabelnya sama sekali:
--   DROP TABLE IF EXISTS public.profiles;
--   DROP TABLE IF EXISTS public.pengajuan_cuti;
--   DROP TABLE IF EXISTS public.cutu;
