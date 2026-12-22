-- Trip guides: the places on a trip postcard (restaurant, sight, hotel...), with a rating and a tip,
-- that friends can browse, search and save for their own trips.

create table public.stops (
  id          uuid primary key,
  postcard_id uuid not null references public.postcards(id) on delete cascade,
  author_id   uuid not null references public.profiles(id) on delete cascade,
  photo_id    uuid references public.photos(id) on delete set null,
  position    smallint not null check (position between 0 and 99),
  name        text not null check (char_length(name) between 1 and 80),
  category    text not null check (category in ('food','cafe','night','shop','sight','stay','nature','transit','other')),
  city        text not null default '' check (char_length(city) <= 60),
  lat         double precision not null check (lat between -90 and 90),
  lng         double precision not null check (lng between -180 and 180),
  rating      text check (rating in ('loved','fine','skip')),
  tip         text not null default '' check (char_length(tip) <= 200),
  visited_at  timestamptz not null,
  created_at  timestamptz not null default now(),
  unique (postcard_id, position)
);
create index stops_postcard on public.stops (postcard_id, position);
create index stops_author on public.stops (author_id);
alter table public.stops enable row level security;
create policy stops_select on public.stops for select to authenticated using (private.can_see_postcard(postcard_id));

create table public.saved_stops (
  user_id    uuid not null references public.profiles(id) on delete cascade,
  stop_id    uuid not null references public.stops(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, stop_id)
);
alter table public.saved_stops enable row level security;
create policy saved_select on public.saved_stops for select to authenticated using (user_id = (select auth.uid()));

-- New tables get broad default grants on Supabase: take them all back, then allow reading only.
revoke all on public.stops, public.saved_stops from anon, authenticated;
grant select on public.stops, public.saved_stops to authenticated;

create or replace function private.stop_json(s public.stops, viewer uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', s.id, 'postcard_id', s.postcard_id, 'author_id', s.author_id, 'photo_id', s.photo_id,
    'position', s.position, 'name', s.name, 'category', s.category, 'city', s.city, 'lat', s.lat, 'lng', s.lng,
    'rating', s.rating, 'tip', s.tip, 'visited_at', s.visited_at,
    'saved', exists (select 1 from public.saved_stops v where v.stop_id = s.id and v.user_id = viewer))
$$;

-- Postcards now carry their stops.
create or replace function private.postcard_json(p public.postcards, viewer uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', p.id, 'author_id', p.author_id, 'kind', p.kind, 'title', p.title, 'caption', p.caption,
    'place', p.place, 'start_date', p.start_date, 'end_date', p.end_date, 'created_at', p.created_at,
    'photos', coalesce((select jsonb_agg(jsonb_build_object('id', ph.id, 'path', ph.path, 'thumb_path', ph.thumb_path,
        'lat', ph.lat, 'lng', ph.lng, 'precise', ph.precise, 'taken_at', ph.taken_at, 'caption', ph.caption,
        'width', ph.width, 'height', ph.height, 'position', ph.position) order by ph.position)
      from public.photos ph where ph.postcard_id = p.id), '[]'::jsonb),
    'stops', coalesce((select jsonb_agg(private.stop_json(s, viewer) order by s.position)
      from public.stops s where s.postcard_id = p.id), '[]'::jsonb),
    'reactions', coalesce((select jsonb_agg(jsonb_build_object('kind', r.kind, 'count', r.n))
      from (select kind, count(*)::int n from public.reactions where postcard_id = p.id group by kind) r), '[]'::jsonb),
    'my_reaction', (select kind from public.reactions where postcard_id = p.id and user_id = viewer),
    'reply_count', (select count(*)::int from public.replies where postcard_id = p.id))
$$;

-- Sets the stops of your own trip postcard (replaces any earlier list).
create or replace function public.set_stops(p_postcard uuid, p_stops jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := private.require_user(); v_p public.postcards%rowtype; v_s jsonb; v_photo uuid;
begin
  select * into v_p from public.postcards where id = p_postcard and author_id = v_me;
  if not found then raise exception 'That postcard is gone.' using errcode = 'P0002'; end if;
  if jsonb_typeof(p_stops) <> 'array' or jsonb_array_length(p_stops) > 100 then
    raise exception 'A guide can have up to 100 places.' using errcode = 'P0001';
  end if;
  delete from public.stops where postcard_id = p_postcard;
  for v_s in select * from jsonb_array_elements(p_stops) loop
    v_photo := private.uuid_or_null(v_s->>'photo_id');
    -- A stop can only point at a photo of this same postcard.
    if v_photo is not null and not exists (select 1 from public.photos where id = v_photo and postcard_id = p_postcard) then
      v_photo := null;
    end if;
    insert into public.stops (id, postcard_id, author_id, photo_id, position, name, category, city, lat, lng, rating, tip, visited_at)
    values (gen_random_uuid(), p_postcard, v_me, v_photo, (v_s->>'position')::smallint, v_s->>'name', v_s->>'category',
            coalesce(v_s->>'city', ''), (v_s->>'lat')::double precision, (v_s->>'lng')::double precision,
            nullif(v_s->>'rating', ''), coalesce(v_s->>'tip', ''), (v_s->>'visited_at')::timestamptz);
  end loop;
  return private.postcard_json(v_p, v_me);
end $$;

-- Save or unsave a friend's place for your own trip.
create or replace function public.save_stop(p_stop uuid, p_saved boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := private.require_user(); v_post uuid;
begin
  select postcard_id into v_post from public.stops where id = p_stop;
  if v_post is null or not private.can_see_postcard(v_post) then
    raise exception 'That place is gone.' using errcode = 'P0002';
  end if;
  if p_saved then
    if (select count(*) from public.saved_stops where user_id = v_me) >= 2000 then
      raise exception 'Your saved list is full.' using errcode = 'P0001';
    end if;
    insert into public.saved_stops (user_id, stop_id) values (v_me, p_stop) on conflict do nothing;
  else
    delete from public.saved_stops where user_id = v_me and stop_id = p_stop;
  end if;
end $$;

-- A place, who shared it, and the postcard it's from (for search results and the saved list).
create or replace function private.place_result(s public.stops, viewer uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select private.stop_json(s, viewer) || jsonb_build_object(
    'author', (select private.profile_json(pr) from public.profiles pr where pr.id = s.author_id),
    'postcard_title', (select title from public.postcards where id = s.postcard_id),
    'thumb_path', (select thumb_path from public.photos where id = s.photo_id))
$$;

create or replace function public.my_saved_stops() returns setof jsonb
language sql stable security definer set search_path = '' as $$
  select private.place_result(s, auth.uid()) from public.saved_stops v join public.stops s on s.id = v.stop_id
  where v.user_id = auth.uid() and private.can_see_postcard(s.postcard_id)
  order by v.created_at desc limit 500
$$;

-- Your friends' (and your own) places matching a city, country or place name.
create or replace function public.search_places(p_query text) returns setof jsonb
language sql stable security definer set search_path = '' as $$
  with q as (select '%' || replace(replace(replace(left(trim(coalesce(p_query, '')), 60), '\', '\\'), '%', '\%'), '_', '\_') || '%' as pat)
  select private.place_result(s, auth.uid()) from public.stops s join public.postcards p on p.id = s.postcard_id, q
  where char_length(trim(coalesce(p_query, ''))) >= 2
    and (s.name ilike q.pat or s.city ilike q.pat or p.place ilike q.pat or p.title ilike q.pat)
    and (s.author_id = auth.uid()
         or (private.are_friends(s.author_id, auth.uid()) and not private.is_blocked_between(s.author_id, auth.uid())))
  order by (s.rating = 'loved') desc nulls last, s.created_at desc
  limit 200
$$;

-- Only the app's own functions are callable, by signed-in people only.
do $$ declare f record; begin
  for f in select p.oid::regprocedure sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname = any (array['username_available','my_friends','incoming_requests','outgoing_requests',
        'send_friend_request','respond_friend_request','remove_friend','block_user','unblock_user','my_blocked',
        'create_invite','redeem_invite','feed','user_postcards','create_postcard','delete_postcard','set_reaction',
        'activity','report_content','delete_my_account_prepare','delete_my_account',
        'set_stops','save_stop','my_saved_stops','search_places']) then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
  end loop;
end $$;
revoke all on all functions in schema private from public, anon;
grant execute on all functions in schema private to authenticated;
