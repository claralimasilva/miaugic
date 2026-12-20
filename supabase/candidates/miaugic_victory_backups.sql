-- Candidate only. Never apply before an environment-specific OAuth registration and route review.
BEGIN;
CREATE TABLE public.miaugic_victory_backups (
  owner_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  payload jsonb NOT NULL,
  revision bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
  uploaded_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT miaugic_victory_backup_format CHECK (
    COALESCE(
      CASE WHEN jsonb_typeof(payload) = 'object' AND
                jsonb_typeof(payload->'results') = 'array'
           THEN payload->>'format' = 'miaugic.match-results'
                AND payload->'version' = '1'::jsonb
                AND (payload - ARRAY['format', 'version', 'results']::text[]) = '{}'::jsonb
                AND jsonb_array_length(payload->'results') <= 200
                AND octet_length(payload::text) <= 2097152
           ELSE false END,
      false)
  )
);
ALTER TABLE public.miaugic_victory_backups ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.miaugic_victory_backups FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.miaugic_victory_backups TO authenticated;
CREATE POLICY miaugic_victory_backups_own
ON public.miaugic_victory_backups
FOR ALL TO authenticated
USING (
  owner_id = (select auth.uid())
  AND (select auth.jwt()->>'client_id') IS NOT NULL
  AND (select miau_oauth_private.app_allowed('miaugic'))
)
WITH CHECK (
  owner_id = (select auth.uid())
  AND (select auth.jwt()->>'client_id') IS NOT NULL
  AND (select miau_oauth_private.app_allowed('miaugic'))
);
COMMIT;
