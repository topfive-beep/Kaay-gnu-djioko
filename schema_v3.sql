-- KAAY GNU DJOKO v3 : sécurité de la discussion en direct.
-- À exécuter une fois, après schema_v2.sql (Ctrl+A puis Ctrl+C pour tout copier).
-- MODÉRATION : Table Editor > moderation_signalements (messages signalés, avec les noms).
-- Pour lever une suspension : Table Editor > salons, remettre signale = false.

create table identites (
  uid uuid primary key,
  prenom text not null,
  nom text not null,
  cree timestamptz not null default now()
);
alter table identites enable row level security;
alter table salons add column signale_par uuid;

-- Enregistre le prénom et le nom (non modifiables ensuite par l'étudiant)
create function identifier(p text, n text) returns void
language plpgsql security definer set search_path = public as $$
declare ok constant text := '^[[:alpha:]][[:alpha:] ''’-]{1,39}$';
begin
  if auth.uid() is null then raise exception 'Session requise'; end if;
  if coalesce(btrim(p), '') !~ ok or coalesce(btrim(n), '') !~ ok then
    raise exception 'Écris ton prénom et ton nom (lettres seulement).';
  end if;
  insert into identites (uid, prenom, nom) values (auth.uid(), btrim(p), btrim(n))
    on conflict (uid) do nothing;
end $$;

-- Nom obligatoire, liens interdits, suspension après 3 signalements
create function securite() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return new; end if;  -- administrateur
  if tg_table_name = 'mp' then
    if new.body ~* '(https?://|www\.)' then raise exception 'Les liens sont interdits dans le chat.'; end if;
  elsif tg_op = 'UPDATE' then
    if new.signale and not old.signale then new.signale_par := auth.uid(); end if;
    if new.b is not distinct from old.b then return new; end if;
  end if;
  if not exists (select 1 from identites where uid = auth.uid()) then
    raise exception 'Indique ton prénom et ton nom avant de discuter.';
  end if;
  if (select count(*) from salons where signale and signale_par <> auth.uid() and auth.uid() in (a, b)) >= 3 then
    raise exception 'Discussion suspendue pour toi après plusieurs signalements.';
  end if;
  return new;
end $$;
create trigger securite before insert or update on salons for each row execute function securite();
create trigger securite before insert on mp for each row execute function securite();

-- Le partenaire du direct ne voit que le prénom ; la solidarité reste anonyme
create function partenaire(s uuid) returns text
language sql security definer set search_path = public as $$
  select i.prenom from salons r
  join identites i on i.uid = case when r.a = auth.uid() then r.b else r.a end
  where r.id = s and r.demande is null and auth.uid() in (r.a, r.b)
$$;

create view moderation_signalements with (security_invoker = true) as
  select s.id as salon, m.cree as heure, i.prenom, i.nom, m.body as message,
         m.uid = s.signale_par as a_signale
  from salons s
  join mp m on m.salon = s.id
  left join identites i on i.uid = m.uid
  where s.signale
  order by s.cree desc, m.id;
revoke all on moderation_signalements from anon, authenticated;

grant execute on function identifier(text, text), partenaire(uuid) to authenticated;
