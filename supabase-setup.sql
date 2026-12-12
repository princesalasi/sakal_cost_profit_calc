-- =====================================================================
-- Sakal cost & profit calculator – online storage (Supabase)
--
-- Adds the calculator's batches to the SAME Supabase project as the stock app
-- (sakal_stocks). Uses the stock app's people and PINs: only ADMINS can open
-- the calculator. Nothing in the stock app is changed.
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

-- All batches (not deleted). Admins only.
create or replace function public.calc_get(p_token uuid) returns json
language plpgsql stable security definer set search_path = sakal, public as $$
declare u sakal.users;
begin
  u := sakal.me(p_token); perform sakal.need_admin(u);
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

revoke all on function public.calc_get(uuid), public.calc_save(uuid, jsonb), public.calc_delete(uuid, jsonb) from public;
grant execute on function public.calc_get(uuid), public.calc_save(uuid, jsonb), public.calc_delete(uuid, jsonb) to anon, authenticated;

select 'Calculator storage ready' as result;
