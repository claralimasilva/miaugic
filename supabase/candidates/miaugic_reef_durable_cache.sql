-- Candidate only; apply to a disposable database to validate, not production.
begin;
create schema miaugic_reef_private;
revoke all on schema miaugic_reef_private from public, anon, authenticated, service_role;

create table miaugic_reef_private.price_cache (
  card_key text primary key check (card_key ~ '^[a-f0-9]{64}$'),
  quote_pair jsonb check (pg_catalog.pg_column_size(quote_pair) <= 2048),
  observed_at timestamptz,
  claim_token uuid,
  claim_until timestamptz,
  retry_after timestamptz,
  check ((claim_token is null) = (claim_until is null)),
  check ((quote_pair is null) = (observed_at is null))
);
create table miaugic_reef_private.daily_budget (
  utc_day date primary key,
  calls integer not null check (calls between 0 and 6)
);
alter table miaugic_reef_private.price_cache enable row level security;
alter table miaugic_reef_private.daily_budget enable row level security;
revoke all on all tables in schema miaugic_reef_private from public, anon, authenticated, service_role;

create function public.miaugic_reef_claim(p_card text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_day date := (v_now at time zone 'UTC')::date;
  v_calls integer;
  v_quote jsonb;
  v_token uuid;
  v_row miaugic_reef_private.price_cache%rowtype;
begin
  if p_card is null or p_card !~ '^[a-f0-9]{64}$' then
    raise exception 'invalid card' using errcode = '22023';
  end if;

  -- A fresh hit never takes the global lock or consumes credit.
  select * into v_row from miaugic_reef_private.price_cache where card_key = p_card;
  if v_row.observed_at > v_now - interval '24 hours' then
    return pg_catalog.jsonb_build_object('state', 'hit', 'quote',
      v_row.quote_pair || pg_catalog.jsonb_build_object('observedAt', v_row.observed_at));
  end if;

  -- Misses take the same lock order across workers: budget row, then card.
  insert into miaugic_reef_private.daily_budget (utc_day, calls)
    values (v_day, 0) on conflict (utc_day) do nothing;
  select calls into v_calls from miaugic_reef_private.daily_budget
    where utc_day = v_day for update;
  select * into v_row from miaugic_reef_private.price_cache where card_key = p_card for update;
  v_now := pg_catalog.clock_timestamp();
  if v_day <> (v_now at time zone 'UTC')::date then
    return pg_catalog.jsonb_build_object('state', 'pending', 'quote', null);
  end if;
  if v_row.observed_at > v_now - interval '7 days' then
    v_quote := v_row.quote_pair || pg_catalog.jsonb_build_object('observedAt', v_row.observed_at);
  end if;
  if v_row.observed_at > v_now - interval '24 hours' then
    return pg_catalog.jsonb_build_object('state', 'hit', 'quote', v_quote);
  elsif v_row.claim_until > v_now or v_row.retry_after > v_now then
    return pg_catalog.jsonb_build_object('state', 'pending', 'quote', v_quote);
  elsif v_calls >= 6 then
    return pg_catalog.jsonb_build_object('state', 'capped', 'quote', v_quote);
  end if;

  v_token := pg_catalog.gen_random_uuid();
  insert into miaugic_reef_private.price_cache (card_key, claim_token, claim_until)
    values (p_card, v_token, v_now + interval '45 seconds')
    on conflict (card_key) do update set
      claim_token = excluded.claim_token, claim_until = excluded.claim_until,
      retry_after = null;
  update miaugic_reef_private.daily_budget set calls = calls + 1 where utc_day = v_day;
  return pg_catalog.jsonb_build_object(
    'state', 'claimed', 'quote', v_quote, 'claimToken', v_token);
end;
$$;

-- Only two sanitized finish prices and their individual printings. No seller
-- payload, raw search terms, links, user IDs, credentials, or caller timestamp.
create function miaugic_reef_private.valid_side(side jsonb)
returns boolean
language plpgsql immutable set search_path = ''
as $$
declare
  price jsonb := side->'priceCents';
  edition jsonb := side->'edition';
begin
  if pg_catalog.jsonb_typeof(side) is distinct from 'object'
    or not (side ?& array['priceCents','edition'])
    or (side - array['priceCents','edition']) <> '{}'::jsonb then
    return false;
  end if;
  if price = 'null'::jsonb then return edition = 'null'::jsonb; end if;
  if pg_catalog.jsonb_typeof(price) is distinct from 'number'
    or (price #>> '{}') !~ '^[0-9]{1,9}$' then return false; end if;
  if (price #>> '{}')::numeric > 100000000
    or pg_catalog.jsonb_typeof(edition) is distinct from 'object'
    or not (edition ?& array['code','number','name'])
    or (edition - array['code','number','name']) <> '{}'::jsonb then return false; end if;
  return
    pg_catalog.jsonb_typeof(edition->'code') = 'string'
    and (edition->>'code') ~ '^[A-Za-z0-9]{1,12}$'
    and pg_catalog.jsonb_typeof(edition->'number') = 'string'
    and (edition->>'number') ~ '^[A-Za-z0-9*+._/-]{1,20}$'
    and pg_catalog.jsonb_typeof(edition->'name') = 'string'
    and pg_catalog.char_length(edition->>'name') between 1 and 120
    and (edition->>'name') !~ '[[:cntrl:]]';
end;
$$;
revoke all on function miaugic_reef_private.valid_side(jsonb)
  from public, anon, authenticated, service_role;

create function public.miaugic_reef_finish(p_card text, p_token uuid, p_quote jsonb)
returns boolean
language plpgsql security definer set search_path = ''
as $$
begin
  if p_card is null or p_card !~ '^[a-f0-9]{64}$' or p_token is null then
    raise exception 'invalid claim' using errcode = '22023';
  end if;
  if p_quote is not null then
    if pg_catalog.pg_column_size(p_quote) > 2048
      or pg_catalog.jsonb_typeof(p_quote) is distinct from 'object' then
      raise exception 'invalid quote' using errcode = '22023';
    end if;
    if not (p_quote ?& array['normal','foil'])
      or (p_quote - array['normal','foil']) <> '{}'::jsonb
      or miaugic_reef_private.valid_side(p_quote->'normal') is not true
      or miaugic_reef_private.valid_side(p_quote->'foil') is not true
      or (p_quote->'normal'->'priceCents' = 'null'::jsonb
          and p_quote->'foil'->'priceCents' = 'null'::jsonb) then
      raise exception 'invalid quote' using errcode = '22023';
    end if;
  end if;

  -- An expired token can neither overwrite data nor clear a successor lease.
  -- Failure leaves any stale quote intact and never refunds the credit.
  if p_quote is null then
    update miaugic_reef_private.price_cache
      set claim_token = null, claim_until = null,
          retry_after = pg_catalog.clock_timestamp() + interval '1 hour'
      where card_key = p_card and claim_token = p_token
        and claim_until > pg_catalog.clock_timestamp();
  else
    update miaugic_reef_private.price_cache
      set quote_pair = p_quote, observed_at = pg_catalog.clock_timestamp(),
          claim_token = null, claim_until = null, retry_after = null
      where card_key = p_card and claim_token = p_token
        and claim_until > pg_catalog.clock_timestamp();
  end if;
  return found;
end;
$$;

revoke all on function public.miaugic_reef_claim(text)
  from public, anon, authenticated, service_role;
revoke all on function public.miaugic_reef_finish(text, uuid, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.miaugic_reef_claim(text) to service_role;
grant execute on function public.miaugic_reef_finish(text, uuid, jsonb) to service_role;
commit;
