-- EIDOS Cloud schema. Run once in your Supabase project
-- (Dashboard › SQL editor › paste › Run, or `supabase db push`).
--
-- The server stores only ciphertext for record contents and media. It sees
-- ids, record types, versions, timestamps and device ids, which sync needs.

-- ---------------------------------------------------------------- records
create sequence if not exists public.records_seq;

create table if not exists public.records (
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  id text not null check (char_length(id) between 1 and 80),
  type text not null check (char_length(type) <= 40),
  payload text not null,            -- base64 AES-256-GCM: nonce | ciphertext | mac
  created_at bigint not null,       -- ms since epoch, UTC, set by the creating device
  updated_at bigint not null,       -- ms since epoch, UTC, set by the editing device
  version integer not null check (version > 0),
  device_id text not null,
  deleted boolean not null default false,
  media_path text,                  -- storage object path of the encrypted media file
  seq bigint not null default nextval('public.records_seq'),  -- pull cursor
  server_updated_at timestamptz not null default now(),
  primary key (user_id, id)
);

create index if not exists records_user_seq on public.records (user_id, seq);

create or replace function public.records_touch() returns trigger
language plpgsql as $$
begin
  new.seq := nextval('public.records_seq');
  new.server_updated_at := now();
  return new;
end $$;

drop trigger if exists records_touch on public.records;
create trigger records_touch before update on public.records
for each row execute function public.records_touch();

alter table public.records enable row level security;
drop policy if exists records_own on public.records;
create policy records_own on public.records for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- Optimistic concurrency: a write lands only if its version is newer than the
-- server's. A rejected write is resolved on the device (see lib/core/conflict.dart).
create or replace function public.push_record(
  p_id text, p_type text, p_payload text, p_created_at bigint, p_updated_at bigint,
  p_version integer, p_device_id text, p_deleted boolean, p_media_path text
) returns boolean
language plpgsql security invoker set search_path = public as $$
declare
  current_version integer;
begin
  select version into current_version from records
   where user_id = auth.uid() and id = p_id for update;
  if current_version is null then
    insert into records (user_id, id, type, payload, created_at, updated_at, version, device_id, deleted, media_path)
    values (auth.uid(), p_id, p_type, p_payload, p_created_at, p_updated_at, p_version, p_device_id, p_deleted, p_media_path)
    on conflict (user_id, id) do nothing;
    return found;
  elsif p_version > current_version then
    update records
       set type = p_type, payload = p_payload, updated_at = p_updated_at, version = p_version,
           device_id = p_device_id, deleted = p_deleted, media_path = p_media_path
     where user_id = auth.uid() and id = p_id;
    return true;
  end if;
  return false;
end $$;

grant execute on function public.push_record(text, text, text, bigint, bigint, integer, text, boolean, text) to authenticated;

-- ---------------------------------------------------------------- keyring
-- The data key, wrapped with a key derived from the sync passphrase.
create table if not exists public.keyring (
  user_id uuid primary key default auth.uid() references auth.users (id) on delete cascade,
  wrapped_key text not null,
  salt text not null,
  iterations integer not null,
  created_at timestamptz not null default now()
);

alter table public.keyring enable row level security;
drop policy if exists keyring_own on public.keyring;
create policy keyring_own on public.keyring for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- ---------------------------------------------------------------- media
insert into storage.buckets (id, name, public)
values ('media', 'media', false)
on conflict (id) do nothing;

drop policy if exists media_own_select on storage.objects;
drop policy if exists media_own_insert on storage.objects;
drop policy if exists media_own_update on storage.objects;
drop policy if exists media_own_delete on storage.objects;

create policy media_own_select on storage.objects for select to authenticated
  using (bucket_id = 'media' and (storage.foldername(name))[1] = auth.uid()::text);
create policy media_own_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'media' and (storage.foldername(name))[1] = auth.uid()::text);
create policy media_own_update on storage.objects for update to authenticated
  using (bucket_id = 'media' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'media' and (storage.foldername(name))[1] = auth.uid()::text);
create policy media_own_delete on storage.objects for delete to authenticated
  using (bucket_id = 'media' and (storage.foldername(name))[1] = auth.uid()::text);

-- ---------------------------------------------------------------- Claude usage cap
create table if not exists public.ai_usage (
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  day date not null default current_date,
  count integer not null default 0,
  primary key (user_id, day)
);

alter table public.ai_usage enable row level security;
drop policy if exists ai_usage_own on public.ai_usage;
create policy ai_usage_own on public.ai_usage for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

create or replace function public.ai_take_quota(p_limit integer) returns boolean
language plpgsql security invoker set search_path = public as $$
declare
  c integer;
begin
  insert into ai_usage (user_id, day, count) values (auth.uid(), current_date, 1)
  on conflict (user_id, day) do update set count = ai_usage.count + 1
  returning count into c;
  return c <= p_limit;
end $$;

grant execute on function public.ai_take_quota(integer) to authenticated;
