-- Postcard friends server: schema, row-level security, RPCs and storage rules.
-- Everything a signed-in person can do goes through these rules: tables are read through RLS,
-- and every change that touches another person (friends, invites, blocks) goes through a
-- SECURITY DEFINER function with an empty search_path.

create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to authenticated;

-- ============ Tables ============

create table public.profiles (
  id              uuid primary key references auth.users(id) on delete cascade,
  username        text not null unique check (username ~ '^[a-z0-9_.]{3,20}$' and username !~ '^\.|\.$|\.\.'),
  display_name    text not null default '' check (char_length(display_name) <= 40),
  bio             text not null default '' check (char_length(bio) <= 160),
  home_base       text not null default '' check (char_length(home_base) <= 60),
  home_code       text not null default '' check (home_code ~ '^[A-Z]{0,3}$'),
  next_stop       text not null default '' check (char_length(next_stop) <= 60),
  passport_color  text not null default 'plum' check (passport_color in ('plum','navy','forest','oxblood','midnight','teal')),
  avatar_path     text check (avatar_path is null or avatar_path ~ ('^' || id::text || '/avatar-[0-9a-f-]{36}\.jpg$')),
  favourites      jsonb not null default '[]'::jsonb check (jsonb_typeof(favourites) = 'array' and jsonb_array_length(favourites) <= 4 and octet_length(favourites::text) <= 4000),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

create table public.reserved_usernames (username text primary key);
insert into public.reserved_usernames values
  ('admin'),('administrator'),('postcard'),('postcards'),('support'),('help'),('official'),('team'),
  ('staff'),('moderator'),('mod'),('root'),('system'),('security'),('apple'),('google'),('null'),('undefined'),
  ('me'),('you'),('arrivals'),('settings'),('invite'),('api'),('www');

create table public.friendships (
  user_low     uuid not null references public.profiles(id) on delete cascade,
  user_high    uuid not null references public.profiles(id) on delete cascade,
  requester_id uuid not null,
  status       text not null check (status in ('pending','accepted')),
  created_at   timestamptz not null default now(),
  responded_at timestamptz,
  primary key (user_low, user_high),
  check (user_low < user_high),
  check (requester_id in (user_low, user_high))
);
create index friendships_high on public.friendships (user_high);
create index friendships_requester on public.friendships (requester_id, created_at);

create table public.blocks (
  blocker_id uuid not null references public.profiles(id) on delete cascade,
  blocked_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);
create index blocks_blocked on public.blocks (blocked_id);

create table public.invites (
  id          uuid primary key default gen_random_uuid(),
  inviter_id  uuid not null references public.profiles(id) on delete cascade,
  token_hash  bytea not null unique,
  created_at  timestamptz not null default now(),
  expires_at  timestamptz not null default now() + interval '14 days',
  redeemed_by uuid references public.profiles(id) on delete set null,
  redeemed_at timestamptz
);
create index invites_inviter on public.invites (inviter_id);

create table public.postcards (
  id         uuid primary key,
  author_id  uuid not null references public.profiles(id) on delete cascade,
  kind       text not null check (kind in ('today','week','trip')),
  title      text not null default '' check (char_length(title) <= 60),
  caption    text not null default '' check (char_length(caption) <= 500),
  place      text not null default '' check (char_length(place) <= 80),
  start_date timestamptz not null,
  end_date   timestamptz not null,
  created_at timestamptz not null default now(),
  check (start_date <= end_date)
);
-- The feed reads "friends' newest postcards": this index serves it at any size.
create index postcards_author_created on public.postcards (author_id, created_at desc);

create table public.photos (
  id          uuid primary key,
  postcard_id uuid not null references public.postcards(id) on delete cascade,
  author_id   uuid not null references public.profiles(id) on delete cascade,
  path        text not null unique,
  thumb_path  text not null unique,
  lat         double precision check (lat between -90 and 90),
  lng         double precision check (lng between -180 and 180),
  precise     boolean not null default true,
  taken_at    timestamptz not null,
  caption     text not null default '' check (char_length(caption) <= 200),
  width       int not null check (width between 1 and 8000),
  height      int not null check (height between 1 and 8000),
  position    smallint not null check (position between 0 and 19),
  created_at  timestamptz not null default now(),
  check ((lat is null) = (lng is null)),
  check (path = author_id::text || '/' || postcard_id::text || '/' || id::text || '.jpg'),
  check (thumb_path = author_id::text || '/' || postcard_id::text || '/' || id::text || '-t.jpg')
);
create index photos_postcard on public.photos (postcard_id, position);

create table public.reactions (
  postcard_id uuid not null references public.postcards(id) on delete cascade,
  user_id     uuid not null references public.profiles(id) on delete cascade,
  kind        text not null check (kind in ('wish','been','worthy','save','safe')),
  created_at  timestamptz not null default now(),
  primary key (postcard_id, user_id)
);
create index reactions_user on public.reactions (user_id);

create table public.replies (
  id          uuid primary key default gen_random_uuid(),
  postcard_id uuid not null references public.postcards(id) on delete cascade,
  author_id   uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  body        text not null check (char_length(btrim(body)) between 1 and 500),
  created_at  timestamptz not null default now()
);
create index replies_postcard on public.replies (postcard_id, created_at);
create index replies_author on public.replies (author_id);

create table public.reports (
  id               uuid primary key default gen_random_uuid(),
  reporter_id      uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  postcard_id      uuid references public.postcards(id) on delete set null,
  reported_user_id uuid references public.profiles(id) on delete set null,
  reason           text not null check (char_length(reason) between 1 and 500),
  created_at       timestamptz not null default now(),
  check (postcard_id is not null or reported_user_id is not null)
);

-- ============ Private helpers (not exposed over the API) ============

create or replace function private.is_blocked_between(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.blocks
                 where (blocker_id = a and blocked_id = b) or (blocker_id = b and blocked_id = a))
$$;

create or replace function private.are_friends(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.friendships
                 where user_low = least(a, b) and user_high = greatest(a, b) and status = 'accepted')
$$;

-- You see a profile if it's yours, a friend's, or someone with a pending request either way.
create or replace function private.can_see_profile(p_target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_target = auth.uid()
      or (not private.is_blocked_between(p_target, auth.uid())
          and exists (select 1 from public.friendships
                      where user_low = least(p_target, auth.uid()) and user_high = greatest(p_target, auth.uid())))
$$;

create or replace function private.can_see_postcard(p_postcard uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.postcards p
                 where p.id = p_postcard
                   and (p.author_id = auth.uid()
                        or (private.are_friends(p.author_id, auth.uid())
                            and not private.is_blocked_between(p.author_id, auth.uid()))))
$$;

create or replace function private.uuid_or_null(p text) returns uuid
language sql immutable set search_path = '' as $$
  select case when p ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then p::uuid end
$$;

create or replace function private.require_user() returns uuid
language plpgsql stable set search_path = '' as $$
declare v uuid := auth.uid();
begin
  if v is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  return v;
end $$;

create or replace function private.profile_json(p public.profiles) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('id', p.id, 'username', p.username, 'display_name', p.display_name, 'bio', p.bio,
    'home_base', p.home_base, 'home_code', p.home_code, 'next_stop', p.next_stop, 'passport_color', p.passport_color,
    'avatar_path', p.avatar_path, 'favourites', p.favourites, 'created_at', p.created_at)
$$;

create or replace function private.postcard_json(p public.postcards, viewer uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', p.id, 'author_id', p.author_id, 'kind', p.kind, 'title', p.title, 'caption', p.caption,
    'place', p.place, 'start_date', p.start_date, 'end_date', p.end_date, 'created_at', p.created_at,
    'photos', coalesce((select jsonb_agg(jsonb_build_object('id', ph.id, 'path', ph.path, 'thumb_path', ph.thumb_path,
        'lat', ph.lat, 'lng', ph.lng, 'precise', ph.precise, 'taken_at', ph.taken_at, 'caption', ph.caption,
        'width', ph.width, 'height', ph.height, 'position', ph.position) order by ph.position)
      from public.photos ph where ph.postcard_id = p.id), '[]'::jsonb),
    'reactions', coalesce((select jsonb_agg(jsonb_build_object('kind', r.kind, 'count', r.n))
      from (select kind, count(*)::int n from public.reactions where postcard_id = p.id group by kind) r), '[]'::jsonb),
    'my_reaction', (select kind from public.reactions where postcard_id = p.id and user_id = viewer),
    'reply_count', (select count(*)::int from public.replies where postcard_id = p.id))
$$;

-- ============ Triggers that stamp who and when (clients can't forge them) ============

create or replace function private.profiles_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    new.id := auth.uid(); new.created_at := now();
  else
    new.id := old.id; new.created_at := old.created_at;
  end if;
  new.username := lower(new.username);
  if exists (select 1 from public.reserved_usernames r where r.username = new.username) then
    raise exception 'username_reserved' using errcode = 'P0001';
  end if;
  new.updated_at := now();
  return new;
end $$;
create trigger profiles_guard before insert or update on public.profiles
  for each row execute function private.profiles_guard();

create or replace function private.stamp_author() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_table_name = 'replies' then new.author_id := auth.uid();
  elsif tg_table_name = 'reports' then new.reporter_id := auth.uid();
  end if;
  new.created_at := now();
  return new;
end $$;
create trigger replies_stamp before insert on public.replies for each row execute function private.stamp_author();
create trigger reports_stamp before insert on public.reports for each row execute function private.stamp_author();

-- ============ Row-level security and grants ============

alter table public.profiles enable row level security;
alter table public.reserved_usernames enable row level security;
alter table public.friendships enable row level security;
alter table public.blocks enable row level security;
alter table public.invites enable row level security;
alter table public.postcards enable row level security;
alter table public.photos enable row level security;
alter table public.reactions enable row level security;
alter table public.replies enable row level security;
alter table public.reports enable row level security;

revoke all on all tables in schema public from anon, authenticated;

grant select on public.profiles to authenticated;
grant insert (username, display_name, bio, home_base, home_code, next_stop, passport_color, avatar_path, favourites) on public.profiles to authenticated;
grant update (username, display_name, bio, home_base, home_code, next_stop, passport_color, avatar_path, favourites) on public.profiles to authenticated;
create policy profiles_select on public.profiles for select to authenticated using (private.can_see_profile(id));
create policy profiles_insert on public.profiles for insert to authenticated with check (id = (select auth.uid()));
create policy profiles_update on public.profiles for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));

-- Friendships, blocks and invites: read your own rows; every change goes through functions below.
grant select on public.friendships to authenticated;
create policy friendships_select on public.friendships for select to authenticated
  using ((select auth.uid()) in (user_low, user_high));
grant select on public.blocks to authenticated;
create policy blocks_select on public.blocks for select to authenticated using (blocker_id = (select auth.uid()));
grant select (id, inviter_id, created_at, expires_at, redeemed_at) on public.invites to authenticated;
create policy invites_select on public.invites for select to authenticated using (inviter_id = (select auth.uid()));

-- Postcards and photos: readable by the author and their friends; written only by create_postcard.
grant select on public.postcards to authenticated;
create policy postcards_select on public.postcards for select to authenticated
  using (author_id = (select auth.uid())
         or (private.are_friends(author_id, (select auth.uid())) and not private.is_blocked_between(author_id, (select auth.uid()))));
grant select on public.photos to authenticated;
create policy photos_select on public.photos for select to authenticated using (private.can_see_postcard(postcard_id));

grant select on public.reactions to authenticated;
create policy reactions_select on public.reactions for select to authenticated using (private.can_see_postcard(postcard_id));

grant select, delete on public.replies to authenticated;
grant insert (postcard_id, body) on public.replies to authenticated;
create policy replies_select on public.replies for select to authenticated using (private.can_see_postcard(postcard_id));
create policy replies_insert on public.replies for insert to authenticated
  with check (author_id = (select auth.uid()) and private.can_see_postcard(postcard_id));
create policy replies_delete on public.replies for delete to authenticated
  using (author_id = (select auth.uid())
         or exists (select 1 from public.postcards p where p.id = postcard_id and p.author_id = (select auth.uid())));

-- ============ Functions the app calls ============

create or replace function public.username_available(p_username text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare v text := lower(btrim(p_username));
begin
  perform private.require_user();
  if v !~ '^[a-z0-9_.]{3,20}$' or v ~ '^\.|\.$|\.\.' then return false; end if;
  if exists (select 1 from public.reserved_usernames where username = v) then return false; end if;
  return not exists (select 1 from public.profiles where username = v);
end $$;

create or replace function public.my_friends() returns setof jsonb
language sql stable security definer set search_path = '' as $$
  select private.profile_json(p) from public.friendships f
  join public.profiles p on p.id = case when f.user_low = auth.uid() then f.user_high else f.user_low end
  where auth.uid() in (f.user_low, f.user_high) and f.status = 'accepted'
  order by p.display_name, p.username
$$;

create or replace function public.incoming_requests() returns setof jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('profile', private.profile_json(p), 'created_at', f.created_at)
  from public.friendships f join public.profiles p on p.id = f.requester_id
  where auth.uid() in (f.user_low, f.user_high) and f.status = 'pending' and f.requester_id <> auth.uid()
  order by f.created_at desc
$$;

create or replace function public.outgoing_requests() returns setof jsonb
language sql stable security definer set search_path = '' as $$
  select private.profile_json(p) from public.friendships f
  join public.profiles p on p.id = case when f.user_low = auth.uid() then f.user_high else f.user_low end
  where f.requester_id = auth.uid() and f.status = 'pending'
  order by f.created_at desc
$$;

create or replace function public.send_friend_request(p_username text) returns text
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := private.require_user(); v_target uuid; v_row public.friendships%rowtype;
begin
  select id into v_target from public.profiles where username = lower(btrim(p_username));
  if v_target is null then return 'not_found'; end if;
  if v_target = v_me then return 'self'; end if;
  -- Someone who blocked you looks exactly like someone who doesn't exist.
  if private.is_blocked_between(v_me, v_target) then return 'not_found'; end if;
  if (select count(*) from public.friendships where requester_id = v_me and created_at > now() - interval '1 day') >= 50 then
    raise exception 'Too many friend requests today. Try again tomorrow.' using errcode = 'P0001';
  end if;
  select * into v_row from public.friendships
   where user_low = least(v_me, v_target) and user_high = greatest(v_me, v_target) for update;
  if found then
    if v_row.status = 'pending' and v_row.requester_id = v_target then
      update public.friendships set status = 'accepted', responded_at = now()
       where user_low = v_row.user_low and user_high = v_row.user_high;
      return 'accepted';
    end if;
    return 'already';
  end if;
  insert into public.friendships (user_low, user_high, requester_id, status)
  values (least(v_me, v_target), greatest(v_me, v_target), v_me, 'pending');
  return 'sent';
end $$;

create or replace function public.respond_friend_request(p_from uuid, p_accept boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := private.require_user();
begin
  if p_accept then
    update public.friendships set status = 'accepted', responded_at = now()
     where user_low = least(v_me, p_from) and user_high = greatest(v_me, p_from)
       and status = 'pending' and requester_id = p_from and p_from <> v_me;
    if not found then raise exception 'That request is no longer there.' using errcode = 'P0002'; end if;
  else
    delete from public.friendships
     where user_low = least(v_me, p_from) and user_high = greatest(v_me, p_from)
       and status = 'pending' and requester_id = p_from;
  end if;
end $$;

-- Removes a friend, or cancels your own pending request.
create or replace function public.remove_friend(p_other uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := private.require_user();
begin
  delete from public.friendships where user_low = least(v_me, p_other) and user_high = greatest(v_me, p_other);
end $$;

create or replace function public.block_user(p_other uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := private.require_user();
begin
  if p_other = v_me then return; end if;
  if not exists (select 1 from public.profiles where id = p_other) then return; end if;
  insert into public.blocks (blocker_id, blocked_id) values (v_me, p_other) on conflict do nothing;
  delete from public.friendships where user_low = least(v_me, p_other) and user_high = greatest(v_me, p_other);
  delete from public.reactions r using public.postcards p
   where r.postcard_id = p.id and ((p.author_id = v_me and r.user_id = p_other) or (p.author_id = p_other and r.user_id = v_me));
  delete from public.replies r using public.postcards p
   where r.postcard_id = p.id and ((p.author_id = v_me and r.author_id = p_other) or (p.author_id = p_other and r.author_id = v_me));
end $$;

create or replace function public.unblock_user(p_other uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.blocks where blocker_id = private.require_user() and blocked_id = p_other;
end $$;

create or replace function public.my_blocked() returns setof jsonb
language sql stable security definer set search_path = '' as $$
  select private.profile_json(p) from public.blocks b join public.profiles p on p.id = b.blocked_id
  where b.blocker_id = auth.uid() order by b.created_at desc
$$;

create or replace function public.create_invite() returns text
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := private.require_user(); v_token text;
begin
  if not exists (select 1 from public.profiles where id = v_me) then
    raise exception 'Finish your profile first.' using errcode = 'P0001';
  end if;
  if (select count(*) from public.invites where inviter_id = v_me and created_at > now() - interval '1 day') >= 30 then
    raise exception 'Too many invites today. Try again tomorrow.' using errcode = 'P0001';
  end if;
  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
  insert into public.invites (inviter_id, token_hash) values (v_me, sha256(convert_to(v_token, 'UTF8')));
  return v_token;
end $$;

create or replace function public.redeem_invite(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := private.require_user(); v_inv public.invites%rowtype; v_p public.profiles%rowtype;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' then
    raise exception 'This invite link isn''t valid.' using errcode = 'P0002';
  end if;
  select * into v_inv from public.invites where token_hash = sha256(convert_to(p_token, 'UTF8')) for update;
  if not found or v_inv.redeemed_at is not null or v_inv.expires_at <= now()
     or private.is_blocked_between(v_inv.inviter_id, v_me) then
    raise exception 'This invite link has expired or was already used.' using errcode = 'P0002';
  end if;
  if v_inv.inviter_id = v_me then raise exception 'That''s your own invite link.' using errcode = 'P0001'; end if;
  update public.invites set redeemed_at = now(), redeemed_by = v_me where id = v_inv.id;
  insert into public.friendships (user_low, user_high, requester_id, status, responded_at)
  values (least(v_me, v_inv.inviter_id), greatest(v_me, v_inv.inviter_id), v_inv.inviter_id, 'accepted', now())
  on conflict (user_low, user_high) do update set status = 'accepted', responded_at = now();
  select * into v_p from public.profiles where id = v_inv.inviter_id;
  return private.profile_json(v_p);
end $$;

-- Friends' postcards, newest first, a page at a time (keyset paging scales to any size).
create or replace function public.feed(p_before timestamptz default null, p_limit int default 20) returns setof jsonb
language sql stable security definer set search_path = '' as $$
  select private.postcard_json(p, auth.uid()) from public.postcards p
  where p.author_id in (
          select case when f.user_low = auth.uid() then f.user_high else f.user_low end
          from public.friendships f where auth.uid() in (f.user_low, f.user_high) and f.status = 'accepted')
    and not private.is_blocked_between(p.author_id, auth.uid())
    and (p_before is null or p.created_at < p_before)
  order by p.created_at desc
  limit least(greatest(coalesce(p_limit, 20), 1), 50)
$$;

create or replace function public.user_postcards(p_user uuid, p_before timestamptz default null, p_limit int default 30) returns setof jsonb
language sql stable security definer set search_path = '' as $$
  select private.postcard_json(p, auth.uid()) from public.postcards p
  where p.author_id = p_user
    and (p_user = auth.uid() or (private.are_friends(p_user, auth.uid()) and not private.is_blocked_between(p_user, auth.uid())))
    and (p_before is null or p.created_at < p_before)
  order by p.created_at desc
  limit least(greatest(coalesce(p_limit, 30), 1), 60)
$$;

create or replace function public.create_postcard(p_id uuid, p_kind text, p_title text, p_caption text, p_place text,
                                                  p_start timestamptz, p_end timestamptz, p_photos jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := private.require_user(); v_p public.postcards%rowtype; v_ph jsonb; v_id uuid; v_precise boolean;
        v_lat double precision; v_lng double precision;
begin
  if not exists (select 1 from public.profiles where id = v_me) then
    raise exception 'Finish your profile first.' using errcode = 'P0001';
  end if;
  if jsonb_typeof(p_photos) <> 'array' or jsonb_array_length(p_photos) not between 1 and 20 then
    raise exception 'A postcard needs 1 to 20 photos.' using errcode = 'P0001';
  end if;
  if (select count(*) from public.postcards where author_id = v_me and created_at > now() - interval '1 day') >= 30 then
    raise exception 'That''s a lot of postcards today. Try again tomorrow.' using errcode = 'P0001';
  end if;
  insert into public.postcards (id, author_id, kind, title, caption, place, start_date, end_date)
  values (p_id, v_me, p_kind, coalesce(p_title, ''), coalesce(p_caption, ''), coalesce(p_place, ''), p_start, p_end)
  returning * into v_p;
  for v_ph in select * from jsonb_array_elements(p_photos) loop
    v_id := (v_ph->>'id')::uuid;
    v_precise := coalesce((v_ph->>'precise')::boolean, true);
    v_lat := (v_ph->>'lat')::double precision; v_lng := (v_ph->>'lng')::double precision;
    if not v_precise and v_lat is not null then
      v_lat := round(v_lat::numeric, 2)::double precision; v_lng := round(v_lng::numeric, 2)::double precision;
    end if;
    insert into public.photos (id, postcard_id, author_id, path, thumb_path, lat, lng, precise, taken_at, caption, width, height, position)
    values (v_id, p_id, v_me,
            v_me::text || '/' || p_id::text || '/' || v_id::text || '.jpg',
            v_me::text || '/' || p_id::text || '/' || v_id::text || '-t.jpg',
            v_lat, v_lng, v_precise, (v_ph->>'taken_at')::timestamptz, coalesce(v_ph->>'caption', ''),
            (v_ph->>'width')::int, (v_ph->>'height')::int, (v_ph->>'position')::smallint);
  end loop;
  return private.postcard_json(v_p, v_me);
end $$;

-- Deletes your postcard and returns the photo files to remove from storage.
create or replace function public.delete_postcard(p_id uuid) returns text[]
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := private.require_user(); v_paths text[];
begin
  select coalesce(array_agg(x), '{}') into v_paths from (
    select path x from public.photos where postcard_id = p_id and author_id = v_me
    union all select thumb_path from public.photos where postcard_id = p_id and author_id = v_me) s;
  delete from public.postcards where id = p_id and author_id = v_me;
  if not found then raise exception 'That postcard is gone.' using errcode = 'P0002'; end if;
  return v_paths;
end $$;

create or replace function public.set_reaction(p_postcard uuid, p_kind text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := private.require_user();
begin
  if p_kind is null then
    delete from public.reactions where postcard_id = p_postcard and user_id = v_me;
    return;
  end if;
  if not private.can_see_postcard(p_postcard) then
    raise exception 'That postcard is gone.' using errcode = 'P0002';
  end if;
  insert into public.reactions (postcard_id, user_id, kind) values (p_postcard, v_me, p_kind)
  on conflict (postcard_id, user_id) do update set kind = excluded.kind, created_at = now();
end $$;

-- Reactions, replies and new friends on your side, newest first.
create or replace function public.activity(p_limit int default 60) returns setof jsonb
language sql stable security definer set search_path = '' as $$
  select item from (
    select jsonb_build_object('id', 'r-' || r.postcard_id || '-' || r.user_id, 'kind', 'reaction', 'detail', r.kind,
             'actor', private.profile_json(a), 'postcard_id', p.id, 'postcard_title', p.title, 'created_at', r.created_at) item,
           r.created_at at
    from public.reactions r join public.postcards p on p.id = r.postcard_id join public.profiles a on a.id = r.user_id
    where p.author_id = auth.uid() and r.user_id <> auth.uid() and not private.is_blocked_between(r.user_id, auth.uid())
    union all
    select jsonb_build_object('id', 'p-' || rp.id, 'kind', 'reply', 'detail', left(rp.body, 140),
             'actor', private.profile_json(a), 'postcard_id', p.id, 'postcard_title', p.title, 'created_at', rp.created_at),
           rp.created_at
    from public.replies rp join public.postcards p on p.id = rp.postcard_id join public.profiles a on a.id = rp.author_id
    where p.author_id = auth.uid() and rp.author_id <> auth.uid() and not private.is_blocked_between(rp.author_id, auth.uid())
    union all
    select jsonb_build_object('id', 'f-' || f.user_low || '-' || f.user_high, 'kind', 'friend', 'detail', null,
             'actor', private.profile_json(a), 'postcard_id', null, 'postcard_title', null, 'created_at', f.responded_at),
           f.responded_at
    from public.friendships f join public.profiles a on a.id = case when f.user_low = auth.uid() then f.user_high else f.user_low end
    where auth.uid() in (f.user_low, f.user_high) and f.status = 'accepted' and f.requester_id = auth.uid() and f.responded_at is not null
  ) s order by at desc limit least(greatest(coalesce(p_limit, 60), 1), 100)
$$;

create or replace function public.report_content(p_postcard text, p_user text, p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := private.require_user();
begin
  if (select count(*) from public.reports where reporter_id = v_me and created_at > now() - interval '1 day') >= 20 then
    raise exception 'Thanks, we have your reports. Try again tomorrow.' using errcode = 'P0001';
  end if;
  insert into public.reports (reporter_id, postcard_id, reported_user_id, reason)
  values (v_me, private.uuid_or_null(p_postcard), private.uuid_or_null(p_user), left(coalesce(nullif(btrim(p_reason), ''), 'other'), 500));
end $$;

-- Every file you own, so the app can remove them before the account goes.
create or replace function public.delete_my_account_prepare() returns text[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(x), '{}') from (
    select path x from public.photos where author_id = auth.uid()
    union all select thumb_path from public.photos where author_id = auth.uid()
    union all select avatar_path from public.profiles where id = auth.uid() and avatar_path is not null) s
$$;

-- Deletes your account and, through cascades, everything you made.
create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := private.require_user();
begin
  delete from public.profiles where id = v_me;
  delete from auth.users where id = v_me;
end $$;

-- Only signed-in people may call these; nobody may call the private helpers over the API.
revoke all on all functions in schema private from public, anon;
grant execute on all functions in schema private to authenticated;
-- Only the app's own functions are callable, by signed-in people only (never anything else
-- that happens to live in the public schema).
do $$ declare f record; begin
  for f in select p.oid::regprocedure sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname = any (array['username_available','my_friends','incoming_requests','outgoing_requests',
        'send_friend_request','respond_friend_request','remove_friend','block_user','unblock_user','my_blocked',
        'create_invite','redeem_invite','feed','user_postcards','create_postcard','delete_postcard','set_reaction',
        'activity','report_content','delete_my_account_prepare','delete_my_account']) then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
  end loop;
end $$;

-- ============ Storage: one private bucket, one folder per person ============

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('postcards', 'postcards', false, 4194304, array['image/jpeg'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Upload only into your own folder, only these file names, never overwrite (no update policy).
create policy pc_insert on storage.objects for insert to authenticated with check (
  bucket_id = 'postcards'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and (name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/[0-9a-f-]{36}(-t)?\.jpg$' or name ~ '^[0-9a-f-]{36}/avatar-[0-9a-f-]{36}\.jpg$'));
-- See photos of postcards you can see, and avatars of people you can see.
create policy pc_select on storage.objects for select to authenticated using (
  bucket_id = 'postcards' and (
    private.can_see_postcard(private.uuid_or_null((storage.foldername(name))[2]))
    or (name ~ '^[0-9a-f-]{36}/avatar-[0-9a-f-]{36}\.jpg$' and private.can_see_profile(private.uuid_or_null((storage.foldername(name))[1])))));
create policy pc_delete on storage.objects for delete to authenticated using (
  bucket_id = 'postcards' and (storage.foldername(name))[1] = (select auth.uid())::text);
