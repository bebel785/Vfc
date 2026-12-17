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

-- Qui peut lire et écrire : toute personne connectée à l'appli (connexion anonyme),
-- sauf les fiches privées data/users/<id>/..., réservées à leur propriétaire.
create or replace function public.docs_allowed(p text)
returns boolean language sql stable as $$
  select auth.uid() is not null and (
    p like 'teams/%' or p like 'data/users/' || auth.uid()::text || '/%'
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

grant select, insert, update, delete on public.docs to authenticated;
grant execute on function public.doc_update(text, jsonb) to authenticated;

-- Mises à jour en direct.
do $$ begin
  alter publication supabase_realtime add table public.docs;
exception when duplicate_object then null; end $$;
