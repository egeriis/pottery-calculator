-- The shared design library. One row per design; each person sees only their own.
--
-- updated_at        when the design was last edited, set by the device that edited it.
--                   The newest edit wins: an upload older than the stored row is ignored.
-- deleted_at        set instead of deleting the row, so devices that were offline learn
--                   about the delete when they next sync.
-- server_updated_at set by the database on every accepted write; devices pull rows
--                   changed since the last value they saw.
-- data              the design in the .pot.json format without its name:
--                   { app, version, units: "fired cm", shrink, wall, floor, fill, density, trim, pts }

create table public.designs (
  id uuid primary key,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name text not null default 'Untitled pot' check (char_length(name) <= 200),
  data jsonb not null check (jsonb_typeof(data) = 'object' and pg_column_size(data) < 100000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  server_updated_at timestamptz not null default clock_timestamp()
);

create index designs_user_sync_idx on public.designs (user_id, server_updated_at);

alter table public.designs enable row level security;

create policy "Read own designs" on public.designs
  for select to authenticated using ((select auth.uid()) = user_id);
create policy "Add own designs" on public.designs
  for insert to authenticated with check ((select auth.uid()) = user_id);
create policy "Change own designs" on public.designs
  for update to authenticated using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
create policy "Remove own designs" on public.designs
  for delete to authenticated using ((select auth.uid()) = user_id);

-- Newest edit wins, and the owner and creation time never change.
create function public.designs_before_write() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'UPDATE' then
    if new.updated_at < old.updated_at then
      return null; -- an older edit from a device that was offline: keep what we have
    end if;
    new.user_id := old.user_id;
    new.created_at := old.created_at;
  end if;
  new.server_updated_at := clock_timestamp();
  return new;
end;
$$;

create trigger designs_before_write
  before insert or update on public.designs
  for each row execute function public.designs_before_write();
