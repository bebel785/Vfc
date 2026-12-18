-- Dirigeants : seuls eux peuvent modifier calendrier, scores, effectif et classements.
-- Les autres membres (code du club) peuvent seulement consulter, répondre aux convocations
-- et écrire / supprimer leurs propres messages.
-- À coller dans Supabase > SQL Editor, remplacer CODE-DIRIGEANT (dernière ligne), puis « Run ».

alter table vfc_private.settings add column if not exists admin_hash text;
create table if not exists vfc_private.admins (
  uid uuid primary key,
  label text not null default '',
  added_at timestamptz not null default now()
);

create or replace function vfc_private.set_admin_code(code text)
returns void language sql as $$
  update vfc_private.settings set admin_hash = encode(sha256(convert_to(upper(trim(code)), 'UTF8')), 'hex') where id = 1
$$;
revoke all on function vfc_private.set_admin_code(text) from public;

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from vfc_private.admins where uid = auth.uid())
$$;

-- Saisie du code dirigeant (même limite : 10 essais par heure et par appareil).
create or replace function public.become_admin(code text, label text)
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
             where admin_hash is not null
               and admin_hash = encode(sha256(convert_to(upper(trim(code)), 'UTF8')), 'hex')) then
    insert into vfc_private.members (uid) values (me) on conflict do nothing;
    insert into vfc_private.admins (uid, label) values (me, left(coalesce(trim(label), ''), 60))
      on conflict (uid) do update set label = excluded.label;
    delete from vfc_private.attempts where uid = me;
    return true;
  end if;
  return false;
end $$;

-- Liste des appareils dirigeants (visible des dirigeants seulement).
create or replace function public.list_admins()
returns table (uid uuid, label text, added_at timestamptz, me boolean)
language sql stable security definer set search_path = '' as $$
  select a.uid, a.label, a.added_at, a.uid = auth.uid()
  from vfc_private.admins a
  where exists (select 1 from vfc_private.admins x where x.uid = auth.uid())
  order by a.added_at
$$;

create or replace function public.remove_admin(target uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from vfc_private.admins where uid = auth.uid()) then
    raise exception 'not_admin' using errcode = '42501';
  end if;
  delete from vfc_private.admins where uid = target;
end $$;

-- Réponse à une convocation : tout membre, uniquement le champ r d'un événement.
create or replace function public.set_rsvp(p text, pid text, v text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not (select public.is_member()) then raise exception 'not_member' using errcode = '42501'; end if;
  if p !~ '^teams/[a-z0-9]+/events/[A-Za-z0-9_-]+$' or pid !~ '^[A-Za-z0-9_-]{1,40}$'
     or v not in ('y', 'n', 'm', '') then
    raise exception 'invalid' using errcode = '22023';
  end if;
  update public.docs
     set data = jsonb_set(data, '{r}', coalesce(data -> 'r', '{}'::jsonb) || jsonb_build_object(pid, v)),
         updated_at = now()
   where path = p;
  if not found then raise exception 'not_found' using errcode = 'P0002'; end if;
end $$;

revoke all on function public.is_admin() from public, anon;
revoke all on function public.become_admin(text, text) from public, anon;
revoke all on function public.list_admins() from public, anon;
revoke all on function public.remove_admin(uuid) from public, anon;
revoke all on function public.set_rsvp(text, text, text) from public, anon;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.become_admin(text, text) to authenticated;
grant execute on function public.list_admins() to authenticated;
grant execute on function public.remove_admin(uuid) to authenticated;
grant execute on function public.set_rsvp(text, text, text) to authenticated;

-- Nouvelles règles d'écriture.
create or replace function public.is_msg_path(p text)
returns boolean language sql immutable as $$ select p ~ '^teams/[a-z0-9]+/msgs/[A-Za-z0-9_-]+$' $$;
create or replace function public.own_user_path(p text)
returns boolean language sql stable as $$
  select auth.uid() is not null and p like 'data/users/' || auth.uid()::text || '/%'
$$;

drop policy if exists docs_insert on public.docs;
drop policy if exists docs_update on public.docs;
drop policy if exists docs_delete on public.docs;
create policy docs_insert on public.docs for insert to authenticated with check (
  public.own_user_path(path)
  or (path like 'teams/%' and public.is_admin())
  or (public.is_msg_path(path) and public.is_member() and data ->> 'uid' = auth.uid()::text)
);
create policy docs_update on public.docs for update to authenticated
  using (public.own_user_path(path) or (path like 'teams/%' and public.is_admin()))
  with check (public.own_user_path(path) or (path like 'teams/%' and public.is_admin()));
create policy docs_delete on public.docs for delete to authenticated using (
  public.own_user_path(path)
  or (path like 'teams/%' and public.is_admin())
  or (public.is_msg_path(path) and public.is_member() and data ->> 'uid' = auth.uid()::text)
);

-- Choix du code dirigeant : remplacez CODE-DIRIGEANT (gardez les $$ de chaque côté).
select vfc_private.set_admin_code($$CODE-DIRIGEANT$$);
