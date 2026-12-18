-- Appli VFC : table des données et règles d'accès.
-- À coller dans Supabase > SQL Editor, puis « Run ». Peut être relancé sans risque.

create table if not exists public.docs (
  path       text primary key,            -- ex. teams/veterans/events/j11
  coll       text not null,               -- ex. teams/veterans/events
  id         text not null,               -- ex. j11
  data       jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
create index if not exists docs_coll_idx on public.docs (coll);

-- Fusion profonde de deux objets JSON (comme « update » dans l'appli).
create or replace function public.jsonb_deep_merge(a jsonb, b jsonb)
returns jsonb language sql immutable as $$
  select case
    when jsonb_typeof(a) = 'object' and jsonb_typeof(b) = 'object' then
      coalesce((
        select jsonb_object_agg(k,
          case when a ? k and b ? k then public.jsonb_deep_merge(a -> k, b -> k)
               when b ? k then b -> k else a -> k end)
        from (select jsonb_object_keys(a) k union select jsonb_object_keys(b)) keys
      ), '{}'::jsonb)
    else b end
$$;

-- Mise à jour atomique d'un document existant (évite d'écraser les réponses des autres).
create or replace function public.doc_update(p text, patch jsonb)
returns void language plpgsql security invoker as $$
begin
  update public.docs set data = public.jsonb_deep_merge(data, patch), updated_at = now() where path = p;
  if not found then raise exception 'not_found' using errcode = 'P0002'; end if;
end $$;

-- Code du club : stocké (haché) dans un schéma privé, invisible depuis l'appli.
create schema if not exists vfc_private;
revoke all on schema vfc_private from public;
create table if not exists vfc_private.settings (id int primary key default 1 check (id = 1), code_hash text not null);
create table if not exists vfc_private.members (uid uuid primary key, joined_at timestamptz not null default now());
create table if not exists vfc_private.attempts (uid uuid primary key, n int not null default 0, since timestamptz not null default now());

-- À utiliser dans le SQL Editor pour choisir ou changer le code (voir 3-code-du-club.sql).
create or replace function vfc_private.set_club_code(code text)
returns void language sql as $$
  insert into vfc_private.settings (id, code_hash)
  values (1, encode(sha256(convert_to(upper(trim(code)), 'UTF8')), 'hex'))
  on conflict (id) do update set code_hash = excluded.code_hash
$$;

-- L'appareil connecté fait-il partie du club ?
create or replace function public.is_member()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from vfc_private.members where uid = auth.uid())
$$;

-- Saisie du code : 10 essais par heure et par appareil.
create or replace function public.join_club(code text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); tries int;
begin
  if me is null then return false; end if;
  insert into vfc_private.attempts as a (uid, n, since) values (me, 1, now())
  on conflict (uid) do update set
    n     = case when a.since < now() - interval '1 hour' then 1 else a.n + 1 end,
    since = case when a.since < now() - interval '1 hour' then now() else a.since end
  returning n into tries;
  if tries > 10 then raise exception 'too_many_attempts' using errcode = 'P0001'; end if;
  if exists (select 1 from vfc_private.settings
             where code_hash = encode(sha256(convert_to(upper(trim(code)), 'UTF8')), 'hex')) then
    insert into vfc_private.members (uid) values (me) on conflict do nothing;
    delete from vfc_private.attempts where uid = me;
    return true;
  end if;
  return false;
end $$;

revoke all on function vfc_private.set_club_code(text) from public;
revoke all on function public.is_member() from public, anon;
revoke all on function public.join_club(text) from public, anon;
grant execute on function public.is_member() to authenticated;
grant execute on function public.join_club(text) to authenticated;

-- Qui peut lire et écrire : les appareils qui ont saisi le code du club,
-- sauf les fiches privées data/users/<id>/..., réservées à leur propriétaire.
create or replace function public.docs_allowed(p text)
returns boolean language sql stable as $$
  select auth.uid() is not null and (
    (p like 'teams/%' and public.is_member())
    or p like 'data/users/' || auth.uid()::text || '/%'
  )
$$;

alter table public.docs enable row level security;
alter table public.docs replica identity full;

drop policy if exists docs_select on public.docs;
drop policy if exists docs_insert on public.docs;
drop policy if exists docs_update on public.docs;
drop policy if exists docs_delete on public.docs;
create policy docs_select on public.docs for select to authenticated using (public.docs_allowed(path));
create policy docs_insert on public.docs for insert to authenticated with check (public.docs_allowed(path));
create policy docs_update on public.docs for update to authenticated using (public.docs_allowed(path)) with check (public.docs_allowed(path));
create policy docs_delete on public.docs for delete to authenticated using (public.docs_allowed(path));

revoke all on public.docs from anon;
grant select, insert, update, delete on public.docs to authenticated;
grant execute on function public.doc_update(text, jsonb) to authenticated;

-- Tâche de mise à jour automatique (clé service_role).
grant select, insert, update, delete on public.docs to service_role;
grant execute on function public.doc_update(text, jsonb) to service_role;

-- Mises à jour en direct.
do $$ begin
  alter publication supabase_realtime add table public.docs;
exception when duplicate_object then null; end $$;
