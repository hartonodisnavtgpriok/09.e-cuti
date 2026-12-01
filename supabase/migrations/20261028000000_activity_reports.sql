CREATE TABLE IF NOT EXISTS public.activity_reports (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  report_date date NOT NULL,
  activity text NOT NULL CHECK (char_length(btrim(activity)) BETWEEN 1 AND 2000),
  output text NOT NULL CHECK (char_length(btrim(output)) BETWEEN 1 AND 2000),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT activity_reports_user_date_unique UNIQUE (user_id, report_date)
);

ALTER TABLE public.activity_reports ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS activity_reports_select_own ON public.activity_reports;
CREATE POLICY activity_reports_select_own
  ON public.activity_reports FOR SELECT TO authenticated
  USING (user_id = auth.uid());

DROP POLICY IF EXISTS activity_reports_insert_own ON public.activity_reports;
CREATE POLICY activity_reports_insert_own
  ON public.activity_reports FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS activity_reports_update_own ON public.activity_reports;
CREATE POLICY activity_reports_update_own
  ON public.activity_reports FOR UPDATE TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS activity_reports_delete_own ON public.activity_reports;
CREATE POLICY activity_reports_delete_own
  ON public.activity_reports FOR DELETE TO authenticated
  USING (user_id = auth.uid());

GRANT SELECT, INSERT, UPDATE, DELETE ON public.activity_reports TO authenticated;
REVOKE ALL ON public.activity_reports FROM anon;
