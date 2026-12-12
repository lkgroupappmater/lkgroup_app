-- Only counters are retained: one row per account plus the shared allowance.
create schema if not exists lk_private;
create table lk_private.translation_usage (
  actor uuid primary key,
  usage_day date not null,
  reserved integer not null check (reserved >= 0)
);
alter table lk_private.translation_usage enable row level security;
revoke all on lk_private.translation_usage from public, anon, authenticated;

create function public.reserve_lk_translation(p_bytes integer,p_segments integer)
returns text language plpgsql volatile security definer set search_path='' as $$
declare
  actor_id uuid := auth.uid();
  shared_id constant uuid := '00000000-0000-0000-0000-000000000000';
  usage_date date := (now() at time zone 'UTC')::date;
  account_role text;
  amount integer;
  account_used integer;
  shared_used integer;
begin
  if actor_id is null or actor_id=shared_id then return 'denied'; end if;
  select p.role into account_role from public.profiles p where p.id=actor_id
    and p.approval_status='approved' and coalesce(p.deletion_status,'active')='active' and p.deleted_at is null;
  if account_role is null or account_role not in ('member','partner','staff','admin') then return 'denied'; end if;
  if p_segments is null or p_bytes is null or p_segments not between 1 and 8
     or p_bytes not between p_segments and 384*p_segments then return 'denied'; end if;
  -- Charge an upper bound on input + output rather than estimating from characters.
  -- At 31,050 neurons / million tokens, 300k reserved tokens use under 10k neurons.
  amount := p_bytes + 2056*p_segments;
  perform pg_advisory_xact_lock(15034017, 21127);
  select reserved into shared_used from lk_private.translation_usage where actor=shared_id and usage_day=usage_date;
  select reserved into account_used from lk_private.translation_usage where actor=actor_id and usage_day=usage_date;
  if coalesce(shared_used,0)+amount>300000 or
     (account_role in ('member','partner') and coalesce(account_used,0)+amount>60000) then return 'limit'; end if;
  insert into lk_private.translation_usage (actor,usage_day,reserved) values
    (shared_id,usage_date,coalesce(shared_used,0)+amount),(actor_id,usage_date,coalesce(account_used,0)+amount)
    on conflict (actor) do update set usage_day=excluded.usage_day,reserved=excluded.reserved;
  return 'allowed';
end;
$$;
revoke all on function public.reserve_lk_translation(integer,integer) from public, anon;
grant execute on function public.reserve_lk_translation(integer,integer) to authenticated;
