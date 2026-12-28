-- KAAY GNU DJOKO v2 : à exécuter une fois, APRÈS schema.sql.
-- MODÉRATION : Table Editor > salons, filtrer signale = true,
-- puis lire dans la table mp les messages de ce salon.

alter table posts drop constraint posts_category_check;
alter table posts add constraint posts_category_check check (category in
  ('libres','culture','universite','actualites','education','debats','loisirs','conseils','solidarite'));

-- Demandes d'aide : anonymes et sans réponses publiques
create function solidarite() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.category = 'solidarite' then new.author := 'Anonyme'; end if;
  if exists (select 1 from posts where id = new.parent_id and category = 'solidarite') then
    raise exception 'Les réponses à une demande sont privées.';
  end if;
  return new;
end $$;
create trigger solidarite before insert on posts for each row execute function solidarite();

-- Conversations privées : aucun accès direct aux tables, tout passe par les fonctions
create table salons (
  id uuid primary key default gen_random_uuid(),
  demande bigint references posts(id) on delete cascade,  -- vide = discussion en direct
  a uuid not null,
  b uuid,
  vu timestamptz not null default now(),
  ferme boolean not null default false,
  signale boolean not null default false,
  cree timestamptz not null default now()
);
create table mp (
  id bigint generated always as identity primary key,
  salon uuid not null references salons(id) on delete cascade,
  uid uuid not null default auth.uid(),
  body text not null check (char_length(body) between 1 and 500),
  cree timestamptz not null default now()
);
alter table salons enable row level security;
alter table mp enable row level security;

create function direct(ancien uuid default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare s uuid;
begin
  if auth.uid() is null then raise exception 'Session requise'; end if;
  perform pg_advisory_xact_lock(7);
  if exists (select 1 from salons where id = ancien and a = auth.uid() and b is not null and not ferme) then
    return ancien;
  end if;
  update salons set ferme = true where demande is null and not ferme and auth.uid() in (a, b);
  select id into s from salons
    where demande is null and b is null and not ferme and vu > now() - interval '20 seconds' limit 1;
  if s is null then insert into salons (a) values (auth.uid()) returning id into s;
  else update salons set b = auth.uid() where id = s;
  end if;
  return s;
end $$;

create function aider(d bigint) returns uuid
language plpgsql security definer set search_path = public as $$
declare s uuid; qui uuid;
begin
  select uid into qui from posts where id = d and category = 'solidarite' and not hidden;
  if auth.uid() is null or qui is null or qui = auth.uid() then
    raise exception 'Tu ne peux pas répondre à cette demande.';
  end if;
  select id into s from salons where demande = d and b = auth.uid();
  if s is null then
    if (select count(*) from salons where b = auth.uid() and demande is not null
        and cree > now() - interval '1 day') >= 5 then
      raise exception 'Limite atteinte : 5 propositions d’aide par jour.';
    end if;
    insert into salons (demande, a, b) values (d, qui, auth.uid()) returning id into s;
  end if;
  return s;
end $$;

create function etat(s uuid) returns json
language plpgsql security definer set search_path = public as $$
declare r salons;
begin
  select * into r from salons where id = s and auth.uid() in (a, b);
  if not found then raise exception 'Conversation introuvable'; end if;
  if r.b is null then update salons set vu = now() where id = s; end if;
  return json_build_object(
    'direct', r.demande is null,
    'attente', r.b is null,
    'ferme', r.ferme,
    'demandeur', r.demande is not null and r.a = auth.uid(),
    'msgs', (select coalesce(json_agg(json_build_object('moi', m.uid = auth.uid(), 'body', m.body) order by m.id), '[]')
             from mp m where m.salon = s));
end $$;

create function envoyer(s uuid, t text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from salons where id = s and auth.uid() in (a, b) and b is not null and not ferme) then
    raise exception 'Conversation terminée.';
  end if;
  if (select count(*) from mp where uid = auth.uid() and cree > now() - interval '1 minute') >= 20 then
    raise exception 'Doucement : attends un instant.';
  end if;
  if exists (select 1 from banned_words where position(lower(word) in lower(t)) > 0) then
    raise exception 'Ce message contient un terme interdit.';
  end if;
  insert into mp (salon, body) values (s, t);
end $$;

create function finir(s uuid, motif text) returns void
language plpgsql security definer set search_path = public as $$
begin
  update salons set ferme = true, signale = signale or motif = 'signaler'
    where id = s and auth.uid() in (a, b);
  if motif = 'resolu' then  -- seul le demandeur peut retirer sa demande
    update posts set hidden = true
      where id = (select demande from salons where id = s and a = auth.uid());
  end if;
end $$;

create function mes_salons() returns table (id uuid, titre text, demandeur boolean, ferme boolean)
language sql security definer set search_path = public as $$
  select s.id, p.title, s.a = auth.uid(), s.ferme
  from salons s join posts p on p.id = s.demande
  where auth.uid() in (s.a, s.b)
  order by s.cree desc
$$;
