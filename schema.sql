-- KAAY GNU DJOKO : à exécuter une fois dans Supabase > SQL Editor.
-- Activer aussi « Anonymous sign-ins » (Authentication).
-- Si beaucoup d'étudiants partagent le même Wi-Fi, augmenter la limite
-- des connexions anonymes (Authentication > Rate Limits).
--
-- MODÉRATION : Table Editor > posts. Trier par « reports », cocher « hidden »
-- ou supprimer la ligne. Pour réafficher : hidden = false ET reports = 0.
-- Ajouter les mots interdits dans la table banned_words.

create table posts (
  id bigint generated always as identity primary key,
  parent_id bigint references posts(id) on delete cascade,
  category text not null check (category in ('libres','culture','universite','actualites','education','debats','loisirs')),
  title text check (char_length(title) <= 120),
  author text not null check (char_length(author) between 2 and 30),
  body text not null check (char_length(body) between 1 and 2000),
  likes int not null default 0,
  reports int not null default 0,
  hidden boolean not null default false,
  uid uuid default auth.uid(),
  created_at timestamptz not null default now(),
  check (parent_id is not null or title is not null)
);
create table actions (
  post_id bigint references posts(id) on delete cascade,
  uid uuid,
  kind text check (kind in ('like','report')),
  primary key (post_id, uid, kind)
);
create table banned_words (word text primary key check (word <> ''));

alter table posts enable row level security;
alter table actions enable row level security;
alter table banned_words enable row level security;

-- Le public ne voit jamais uid, reports ni hidden
revoke all on posts from anon, authenticated;
grant select (id,parent_id,category,title,author,body,likes,created_at) on posts to anon, authenticated;
grant insert (parent_id,category,title,author,body) on posts to authenticated;
create policy lire on posts for select using (not hidden);
create policy ecrire on posts for insert to authenticated with check (true);

-- Anti-spam : 5 messages par minute, et mots interdits
create function check_post() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from posts where uid = auth.uid() and created_at > now() - interval '1 minute') >= 5 then
    raise exception 'Trop de messages : patiente une minute.';
  end if;
  if exists (select 1 from banned_words
             where position(lower(word) in lower(concat_ws(' ', new.author, new.title, new.body))) > 0) then
    raise exception 'Ce message contient un terme interdit.';
  end if;
  return new;
end $$;
create trigger check_post before insert on posts for each row execute function check_post();

-- Réactions et signalements : une fois par personne, masquage à 5 signalements
create function act(p bigint, k text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Session requise'; end if;
  insert into actions values (p, auth.uid(), k) on conflict do nothing;
  if found then
    update posts set
      likes = likes + (k = 'like')::int,
      reports = reports + (k = 'report')::int,
      hidden = hidden or (k = 'report' and reports >= 4)
    where id = p;
  end if;
end $$;
revoke execute on function act from public, anon;
grant execute on function act to authenticated;

alter publication supabase_realtime add table posts;
