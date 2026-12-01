CREATE TABLE IF NOT EXISTS public.nip_login_attempts (
  bucket text NOT NULL,
  window_start timestamptz NOT NULL,
  attempts integer NOT NULL,
  PRIMARY KEY (bucket, window_start)
);

ALTER TABLE public.nip_login_attempts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.nip_login_attempts FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.nip_login_resolve(p_nip text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  v_global_window timestamptz := date_trunc('minute', now());
  v_nip_window timestamptz := date_bin('10 minutes', now(), '2000-01-01 00:00:00+00'::timestamptz);
  v_count integer;
  v_email text;
  v_user_id uuid;
BEGIN
  IF p_nip IS NULL OR p_nip !~ '^[0-9]{8,32}$' THEN
    RAISE EXCEPTION 'invalid_nip';
  END IF;

  DELETE FROM public.nip_login_attempts WHERE window_start < now() - interval '20 minutes';

  INSERT INTO public.nip_login_attempts AS a (bucket, window_start, attempts)
  VALUES ('global', v_global_window, 1)
  ON CONFLICT (bucket, window_start) DO UPDATE SET attempts = a.attempts + 1
  RETURNING attempts INTO v_count;
  IF v_count > 100 THEN
    RETURN jsonb_build_object('allowed', false);
  END IF;

  INSERT INTO public.nip_login_attempts AS a (bucket, window_start, attempts)
  VALUES ('nip:' || md5(p_nip), v_nip_window, 1)
  ON CONFLICT (bucket, window_start) DO UPDATE SET attempts = a.attempts + 1
  RETURNING attempts INTO v_count;
  IF v_count > 8 THEN
    RETURN jsonb_build_object('allowed', false);
  END IF;

  SELECT u.id, u.email INTO v_user_id, v_email
  FROM public.employee_links l
  JOIN auth.users u ON u.id = l.user_id
  WHERE public.nip_key(l.nip) = p_nip;

  RETURN jsonb_build_object('allowed', true, 'user_id', v_user_id, 'email', v_email);
END
$$;

REVOKE ALL ON FUNCTION public.nip_login_resolve(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.nip_login_resolve(text) TO service_role;
