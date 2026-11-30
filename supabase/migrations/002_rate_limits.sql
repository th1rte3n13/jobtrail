-- 002_rate_limits.sql
-- Rate limits for the AI advert reader (cost protection) and for failed log-ins (brute-force protection).
-- Both tables are hidden from the API: they are only reachable through the functions below.

------------------------------------------------------------------------------
-- 1. Advert reader: at most 20 reads per hour and 100 per day for each user
------------------------------------------------------------------------------

create table public.advert_parse_usage (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);

create index advert_parse_usage_user_id_created_at_idx
  on public.advert_parse_usage (user_id, created_at);

alter table public.advert_parse_usage enable row level security;
-- No policies and no grants: users can't read, add or delete these rows directly.
revoke all on public.advert_parse_usage from anon, authenticated;

-- Records one advert read for the signed-in user and returns true,
-- or returns false (and records nothing) if they are over the limit.
-- security definer so it can write to the locked-down table; the user always comes from auth.uid().
create or replace function public.claim_advert_parse()
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_user_id uuid := auth.uid();
  last_hour integer;
  last_day integer;
begin
  if current_user_id is null then
    return false;
  end if;

  -- One claim at a time per user, so parallel requests can't slip past the limit.
  perform pg_advisory_xact_lock(hashtextextended('advert_parse:' || current_user_id::text, 0));

  select
    count(*) filter (where created_at > now() - interval '1 hour'),
    count(*)
  into last_hour, last_day
  from public.advert_parse_usage
  where user_id = current_user_id
    and created_at > now() - interval '1 day';

  if last_hour >= 20 or last_day >= 100 then
    return false;
  end if;

  insert into public.advert_parse_usage (user_id) values (current_user_id);

  -- Housekeeping: older rows are no longer needed.
  delete from public.advert_parse_usage
  where user_id = current_user_id
    and created_at < now() - interval '1 day';

  return true;
end;
$$;

revoke all on function public.claim_advert_parse() from public, anon;
grant execute on function public.claim_advert_parse() to authenticated;

------------------------------------------------------------------------------
-- 2. Log-in: at most 5 failures per email+IP and 20 per IP in 15 minutes
------------------------------------------------------------------------------

-- Keys are HMAC-SHA256 hashes made on the server with RATE_LIMIT_SECRET,
-- so no emails or IP addresses are stored, and nobody can forge a key to lock out someone else.
create table public.login_failures (
  id          bigint generated always as identity primary key,
  account_key text not null check (account_key ~ '^[0-9a-f]{64}$'),
  ip_key      text not null check (ip_key ~ '^[0-9a-f]{64}$'),
  created_at  timestamptz not null default now()
);

create index login_failures_account_key_created_at_idx
  on public.login_failures (account_key, created_at);
create index login_failures_ip_key_created_at_idx
  on public.login_failures (ip_key, created_at);
create index login_failures_created_at_idx
  on public.login_failures (created_at);

alter table public.login_failures enable row level security;
revoke all on public.login_failures from anon, authenticated;

-- Called before a log-in attempt (the visitor isn't signed in yet, so anon can call it).
create or replace function public.login_attempt_allowed(p_account_key text, p_ip_key text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select
    (select count(*) from public.login_failures
      where account_key = p_account_key
        and created_at > now() - interval '15 minutes') < 5
    and
    (select count(*) from public.login_failures
      where ip_key = p_ip_key
        and created_at > now() - interval '15 minutes') < 20;
$$;

-- Called after a failed log-in.
create or replace function public.record_login_failure(p_account_key text, p_ip_key text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.login_failures (account_key, ip_key)
  values (p_account_key, p_ip_key);

  -- Housekeeping: only the last 15 minutes matter.
  delete from public.login_failures
  where created_at < now() - interval '1 day';
end;
$$;

revoke all on function public.login_attempt_allowed(text, text) from public;
revoke all on function public.record_login_failure(text, text) from public;
grant execute on function public.login_attempt_allowed(text, text) to anon, authenticated;
grant execute on function public.record_login_failure(text, text) to anon, authenticated;
