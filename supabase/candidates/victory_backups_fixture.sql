-- Isolated disposable DB only: psql -X -v ON_ERROR_STOP=1 -f victory_backups_fixture.sql
-- Stubs basic auth claims and app_allowed. Not a live OAuth or PostgREST test.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE SCHEMA auth;
CREATE SCHEMA miau_oauth_private;
CREATE TABLE auth.users (id uuid PRIMARY KEY);
INSERT INTO auth.users VALUES ('10000000-0000-4000-8000-000000000001'), ('10000000-0000-4000-8000-000000000002');
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT COALESCE(NULLIF(current_setting('request.jwt.claims', true), ''), '{}')::jsonb
$$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT (auth.jwt()->>'sub')::uuid
$$;
CREATE FUNCTION miau_oauth_private.app_allowed(app text) RETURNS bool LANGUAGE sql STABLE AS $$
  SELECT auth.jwt()->>'client_id' = app
$$;
GRANT USAGE ON SCHEMA auth, miau_oauth_private TO authenticated;
\ir miaugic_victory_backups.sql
SET ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"10000000-0000-4000-8000-000000000001","client_id":"miaugic"}', false);
INSERT INTO public.miaugic_victory_backups VALUES (auth.uid(), '{"format":"miaugic.match-results","version":1,"results":[]}');
DO $$
BEGIN
  IF (SELECT count(*) FROM public.miaugic_victory_backups) <> 1 THEN
    RAISE EXCEPTION 'Owner must be able to read own backup';
  END IF;
  BEGIN
    UPDATE public.miaugic_victory_backups SET payload='{"format":"miaugic.match-results","version":1,"results":{} }';
    RAISE EXCEPTION 'Invalid backup accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
END $$;
SELECT set_config('request.jwt.claims', '{"sub":"10000000-0000-4000-8000-000000000002","client_id":"miaugic"}', false);
DO $$
BEGIN
  IF EXISTS (SELECT FROM public.miaugic_victory_backups) THEN
    RAISE EXCEPTION 'Cross-user read';
  END IF;
  DELETE FROM public.miaugic_victory_backups;
  IF FOUND THEN RAISE EXCEPTION 'Cross-user delete'; END IF;
  BEGIN
    INSERT INTO public.miaugic_victory_backups VALUES ('10000000-0000-4000-8000-000000000001', '{"format":"miaugic.match-results","version":1,"results":[]}');
    RAISE EXCEPTION 'Cross-user write';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
SELECT set_config('request.jwt.claims', '{"sub":"10000000-0000-4000-8000-000000000001","client_id":"miau-treino"}', false);
DO $$ BEGIN IF EXISTS (SELECT FROM public.miaugic_victory_backups) THEN RAISE EXCEPTION 'Wrong app can read'; END IF; END $$;
SELECT set_config('request.jwt.claims', '{"sub":"10000000-0000-4000-8000-000000000001"}', false);
DO $$ BEGIN IF EXISTS (SELECT FROM public.miaugic_victory_backups) THEN RAISE EXCEPTION 'Generic session can read'; END IF; END $$;
RESET ROLE;
DO $$ BEGIN IF has_table_privilege('anon', 'public.miaugic_victory_backups', 'SELECT') THEN RAISE EXCEPTION 'Anon can read'; END IF; END $$;
