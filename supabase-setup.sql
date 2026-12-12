-- =====================================================================
-- Sakal cost & profit calculator – online storage (Supabase)
--
-- Adds the calculator's batches to the SAME Supabase project as the stock app
-- (sakal_stocks). Uses the stock app's people and PINs: only ADMINS can open
-- the calculator. Login = type your name + PIN (no list of names is shown);
-- each device then stays logged in (renewed for a year every time it is used).
-- Nothing in the stock app is changed.
--
-- Run ONCE: supabase.com → the Sakal project → SQL Editor → New query →
-- paste this whole file → Run. Safe to run again (it only adds/updates).
-- =====================================================================

-- One row per batch. "data" holds the batch exactly as the calculator saves it.
-- Deleting only marks a row as deleted, so nothing is lost by mistake.
create table if not exists sakal.cost_batches (
  id         text primary key check (id ~ '^[A-Za-z0-9_-]{1,40}$'),
  data       jsonb not null check (jsonb_typeof(data) = 'object'),
  deleted    boolean not null default false,
  updated_at timestamptz not null default now(),
  updated_by int references sakal.users(id)
);
revoke all on sakal.cost_batches from public;
-- Row Level Security on, no policies: nobody reads the table directly; the functions below
-- run as the table owner and still work. (Supabase's SQL editor offers this as "Run and enable RLS".)
alter table sakal.cost_batches enable row level security;

-- Log in by typing name + PIN. Same 5-tries / 15-minute lock as the stock app.
-- A wrong name and a wrong PIN give the same answer, so names can't be guessed one by one.
create or replace function public.calc_login(p_name text, p_pin text) returns json
language plpgsql security definer set search_path = sakal, public as $$
declare u sakal.users; t uuid;
begin
  select * into u from sakal.users where lower(btrim(name)) = lower(btrim(coalesce(p_name, ''))) and active;
  if not found then
    perform extensions.crypt(coalesce(p_pin, ''), extensions.gen_salt('bf')); -- same wait as a real check
    return json_build_object('ok', false, 'error', 'Wrong name or PIN');
  end if;
  if u.locked_until is not null and u.locked_until > now() then
    return json_build_object('ok', false, 'error', 'Too many wrong tries. Try again in ' ||
      greatest(1, ceil(extract(epoch from (u.locked_until - now())) / 60))::int || ' minute(s).');
  end if;
  if p_pin is null or u.pin_hash <> extensions.crypt(p_pin, u.pin_hash) then
    if u.failed + 1 >= 5 then
      update sakal.users set failed = 0, locked_until = now() + interval '15 minutes' where id = u.id;
      insert into sakal.events(user_id, action, details) values (u.id, 'locked', '5 wrong PINs in the calculator – locked for 15 minutes');
    else
      update sakal.users set failed = failed + 1 where id = u.id;
    end if;
    return json_build_object('ok', false, 'error', 'Wrong name or PIN');
  end if;
  update sakal.users set failed = 0, locked_until = null where id = u.id;
  if not u.is_admin then return json_build_object('ok', false, 'error', 'Only admins can use the calculator'); end if;
  insert into sakal.sessions(user_id, expires_at) values (u.id, now() + interval '1 year') returning token into t;
  return json_build_object('ok', true, 'token', t, 'user', json_build_object('id', u.id, 'name', u.name));
end $$;

-- All batches (not deleted). Admins only. Each call keeps this device logged in for another year.
create or replace function public.calc_get(p_token uuid) returns json
language plpgsql volatile security definer set search_path = sakal, public as $$
declare u sakal.users;
begin
  u := sakal.me(p_token); perform sakal.need_admin(u);
  update sakal.sessions set expires_at = greatest(expires_at, now() + interval '1 year') where token = p_token;
  return json_build_object(
    'me', json_build_object('id', u.id, 'name', u.name),
    'batches', (select coalesce(json_agg(b.data || jsonb_build_object('id', b.id) order by b.id), '[]')
                  from sakal.cost_batches b where not b.deleted),
    'server_time', now()
  );
end $$;

-- Save (add or replace) one or more batches: [{ "id": "...", ...batch fields }, ...]
create or replace function public.calc_save(p_token uuid, p_batches jsonb) returns json
language plpgsql security definer set search_path = sakal, public as $$
declare u sakal.users; b jsonb; n int := 0;
begin
  u := sakal.me(p_token); perform sakal.need_admin(u);
  if p_batches is null or jsonb_typeof(p_batches) <> 'array' then raise exception 'Nothing to save'; end if;
  if jsonb_array_length(p_batches) > 2000 then raise exception 'Too many batches at once'; end if;
  for b in select * from jsonb_array_elements(p_batches) loop
    if jsonb_typeof(b) <> 'object' or coalesce(b->>'id', '') !~ '^[A-Za-z0-9_-]{1,40}$' then raise exception 'Batch without a valid id'; end if;
    if length(b::text) > 8000 then raise exception 'Batch is too large'; end if;
    insert into sakal.cost_batches(id, data, deleted, updated_at, updated_by)
    values (b->>'id', b - 'id', false, now(), u.id)
    on conflict (id) do update set data = excluded.data, deleted = false, updated_at = now(), updated_by = u.id;
    n := n + 1;
  end loop;
  return json_build_object('ok', true, 'saved', n);
end $$;

-- Delete batches by id: ["id1", "id2", ...]. They can be brought back by saving them again.
create or replace function public.calc_delete(p_token uuid, p_ids jsonb) returns json
language plpgsql security definer set search_path = sakal, public as $$
declare u sakal.users; n int;
begin
  u := sakal.me(p_token); perform sakal.need_admin(u);
  if p_ids is null or jsonb_typeof(p_ids) <> 'array' then raise exception 'Nothing to delete'; end if;
  update sakal.cost_batches set deleted = true, updated_at = now(), updated_by = u.id
   where id in (select jsonb_array_elements_text(p_ids)) and not deleted;
  get diagnostics n = row_count;
  return json_build_object('ok', true, 'deleted', n);
end $$;

revoke all on function public.calc_login(text, text), public.calc_get(uuid), public.calc_save(uuid, jsonb), public.calc_delete(uuid, jsonb) from public;
grant execute on function public.calc_login(text, text), public.calc_get(uuid), public.calc_save(uuid, jsonb), public.calc_delete(uuid, jsonb) to anon, authenticated;

select 'Calculator storage ready' as result;
