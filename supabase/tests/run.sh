#!/bin/zsh
# Security tests for the friends server: builds a fresh database, applies the migration,
# seeds three people and runs every attack we know of. Prints PASS/FAIL per check.
export LC_ALL=en_US.UTF-8
DIR=${0:A:h}
S=${PGSOCK:-/private/tmp/claude-501/s/577733026575/scratchpad}; PORT=${PGPORT:-5499}
PSQL=(/opt/homebrew/opt/postgresql@16/bin/psql -h $S -p $PORT -U postgres -v ON_ERROR_STOP=1 -X -q)
$PSQL -c "drop database if exists pc_test" -c "create database pc_test" >/dev/null
DB=($PSQL -d pc_test)
$DB -f $DIR/shim.sql >/dev/null || { echo "shim failed"; exit 1; }
for m in $DIR/../migrations/*.sql; do $DB -f $m >/dev/null || { echo "MIGRATION FAILED: $m"; exit 1; }; done
A=00000000-0000-0000-0000-00000000000a; B=00000000-0000-0000-0000-00000000000b; C=00000000-0000-0000-0000-00000000000c
P1=11111111-1111-1111-1111-111111111111; PH=22222222-2222-2222-2222-222222222222
$DB -c "insert into auth.users(id) values ('$A'),('$B'),('$C')" >/dev/null
pass=0; fail=0
as() { # as <uid|anon> <sql>  -> prints output, returns psql status
  local who=$1; shift
  if [[ $who == anon ]]; then
    $DB -tA -c "begin; set local role anon; $1; commit;" 2>&1
  else
    $DB -tA -c "begin; set local role authenticated; set local request.jwt.claims = '{\"sub\":\"$who\",\"role\":\"authenticated\"}'; $1; commit;" 2>&1
  fi
}
ok()   { echo "PASS  $1"; pass=$((pass+1)); }
bad()  { echo "FAIL  $1  -> $2"; fail=$((fail+1)); }
expect_error() { local out; out=$(as $2 "$3"); if [[ $out == *ERROR* ]]; then ok "$1"; else bad "$1" "$out"; fi }
expect_empty() { local out; out=$(as $2 "$3"); if [[ $out != *ERROR* && -z ${out//[[:space:]]/} ]]; then ok "$1"; else bad "$1" "$out"; fi }
expect_value() { local out; out=$(as $2 "$3"); if [[ $out == *"$4"* && $out != *ERROR* ]]; then ok "$1"; else bad "$1" "$out"; fi }

# --- Seed: alice (A) and cara (C) are friends, bob (B) is a stranger. A has postcard P1.
as $A "insert into profiles(username, display_name) values ('alice','Alice')" >/dev/null
as $B "insert into profiles(username, display_name) values ('bob','Bob')" >/dev/null
as $C "insert into profiles(username, display_name) values ('cara','Cara')" >/dev/null
expect_value "C sends a request to A" $C "select send_friend_request('alice')" sent
expect_value "A accepts C" $A "select respond_friend_request('$C', true); select 'done'" done
expect_value "A posts a postcard" $A "select create_postcard('$P1','week','Lisbon','hi','Lisbon','2026-12-01','2026-12-07','[{\"id\":\"$PH\",\"lat\":38.7223,\"lng\":-9.1393,\"precise\":true,\"taken_at\":\"2026-12-02T10:00:00Z\",\"caption\":\"\",\"width\":1600,\"height\":1200,\"position\":0}]'::jsonb)" Lisbon
as $A "insert into storage.objects(bucket_id,name) values('postcards','$A/$P1/$PH.jpg')" >/dev/null

# --- Friends can see, strangers can't.
expect_value "friend C sees A's postcard in feed" $C "select count(*) from feed()" 1
expect_value "friend C sees A's photo file" $C "select count(*) from storage.objects where bucket_id='postcards'" 1
expect_empty "B: feed is empty" $B "select * from feed()"
expect_empty "B: select A's postcards directly" $B "select * from postcards where author_id='$A'"
expect_empty "B: OR-true filter trick" $B "select * from postcards where id='$P1' or true"
expect_empty "B: A's photos" $B "select * from photos where postcard_id='$P1'"
expect_empty "B: user_postcards(A)" $B "select * from user_postcards('$A')"
expect_empty "B: list A's storage files" $B "select * from storage.objects where bucket_id='postcards'"
expect_empty "B: A's profile" $B "select * from profiles where id='$A'"
expect_empty "B: A's friend list" $B "select * from friendships"
expect_error "B: read auth.users (emails)" $B "select * from auth.users"
# --- Writing into someone else's space.
expect_error "B: upload into A's folder" $B "insert into storage.objects(bucket_id,name) values('postcards','$A/$P1/33333333-3333-3333-3333-333333333333.jpg')"
expect_error "B: upload a non-jpg name" $B "insert into storage.objects(bucket_id,name) values('postcards','$B/x.html')"
expect_error "B: path traversal name" $B "insert into storage.objects(bucket_id,name) values('postcards','$B/../$A/x.jpg')"
expect_value "B: update A's file touches nothing" $B "with u as (update storage.objects set name=name where bucket_id='postcards' returning 1) select count(*) from u" 0
expect_value "B: delete A's file touches nothing" $B "with d as (delete from storage.objects where name like '$A/%' returning 1) select count(*) from d" 0
expect_error "B: forge an accepted friendship" $B "insert into friendships(user_low,user_high,requester_id,status) values('$A','$B','$A','accepted')"
expect_error "B: flip a friendship to accepted" $B "update friendships set status='accepted'"
expect_error "B: insert a postcard directly" $B "insert into postcards(id,author_id,kind,start_date,end_date) values(gen_random_uuid(),'$A','week',now(),now())"
expect_error "B: insert a photo directly" $B "insert into photos(id,postcard_id,author_id,path,thumb_path,taken_at,width,height,position) values(gen_random_uuid(),'$P1','$A','x','y',now(),1,1,0)"
expect_error "B: edit A's postcard" $B "update postcards set caption='x' where id='$P1'"
expect_error "B: delete A's postcard via RPC" $B "select delete_postcard('$P1')"
expect_error "B: react to A's postcard" $B "select set_reaction('$P1','wish')"
expect_error "B: reply to A's postcard" $B "insert into replies(postcard_id,body) values('$P1','hi')"
expect_empty "B: read A's replies" $B "select * from replies where postcard_id='$P1'"
expect_error "B: change own profile id to A" $B "update profiles set id='$A'"
expect_value "B: profile id stays B after trying to set it" $B "update profiles set display_name='Bobby'; select id from profiles where username='bob'" $B
expect_error "B: create profile as someone else (second row)" $B "insert into profiles(username) values ('bob2')"
expect_error "B: reserved username" $B "update profiles set username='admin'"
expect_error "B: read invite token hashes" $B "select token_hash from invites"
expect_error "B: redeem a made-up invite" $B "select redeem_invite(repeat('0',64))"
expect_error "B: redeem garbage" $B "select redeem_invite('x'' or 1=1 --')"
# --- Requests and invites.
expect_value "B asks A" $B "select send_friend_request('alice')" sent
expect_error "B can't accept own request" $B "select respond_friend_request('$A', true)"
expect_empty "B still can't see A's postcards while pending" $B "select * from feed()"
expect_value "B can see A's profile while pending" $B "select username from profiles where id='$A'" alice
expect_value "A declines B" $A "select respond_friend_request('$B', false); select 'ok'" ok
TOKEN=$(as $A "select create_invite()" | head -1)
expect_value "B redeems A's invite" $B "select redeem_invite('$TOKEN')->>'username'" alice
expect_value "B now sees A's postcard" $B "select count(*) from feed()" 1
expect_error "C can't reuse the same invite" $C "select redeem_invite('$TOKEN')"
expect_value "B reacts" $B "select set_reaction('$P1','been'); select my_reaction from (select (feed())->>'my_reaction' my_reaction) s" been
expect_value "A sees B's reaction in activity" $A "select count(*) from activity() a where a->>'kind'='reaction'" 1
# --- Blocking cuts everything both ways.
expect_value "A blocks B" $A "select block_user('$B'); select 'ok'" ok
expect_empty "B: feed empty after block" $B "select * from feed()"
expect_empty "B: A's photo file hidden after block" $B "select * from storage.objects where bucket_id='postcards'"
expect_value "B: can't find A after block" $B "select send_friend_request('alice')" not_found
expect_empty "B's reaction removed by block" $A "select * from reactions where user_id='$B'"
expect_empty "B: can't see who blocked them" $B "select * from blocks"
# --- Trip guides: places on a postcard.
S1='[{"position":0,"name":"Time Out Market","category":"food","city":"Lisbon","lat":38.707,"lng":-9.146,"rating":"loved","tip":"go early","visited_at":"2026-12-02T12:00:00Z","photo_id":"'$PH'"},{"position":1,"name":"Miradouro","category":"sight","city":"Lisbon","lat":38.716,"lng":-9.131,"visited_at":"2026-12-02T18:00:00Z"}]'
expect_value "A adds places to own postcard" $A "select jsonb_array_length(set_stops('$P1','$S1'::jsonb)->'stops')" 2
expect_error "C can't add places to A's postcard" $C "select set_stops('$P1','$S1'::jsonb)"
expect_error "B can't add places to A's postcard" $B "select set_stops('$P1','$S1'::jsonb)"
expect_error "B: insert a stop directly" $B "insert into stops(id,postcard_id,author_id,position,name,category,lat,lng,visited_at) values(gen_random_uuid(),'$P1','$B',5,'x','food',0,0,now())"
expect_error "A: bad category refused" $A "select set_stops('$P1','[{\"position\":0,\"name\":\"x\",\"category\":\"<script>\",\"lat\":1,\"lng\":1,\"visited_at\":\"2026-12-02T12:00:00Z\"}]'::jsonb)"
expect_value "friend C sees A's places in the feed" $C "select jsonb_array_length((select f->'stops' from feed() f limit 1))" 2
expect_empty "B: A's places" $B "select * from stops"
expect_value "C finds Lisbon places" $C "select count(*) from search_places('lisbon')" 2
expect_value "C search: % wildcard is literal" $C "select count(*) from search_places('%%')" 0
expect_empty "B: search finds nothing of A's" $B "select * from search_places('lisbon')"
SID=$(as $A "select id from stops where position=0" | tail -1)
expect_value "C saves a place" $C "select save_stop('$SID', true); select count(*) from my_saved_stops()" 1
expect_value "save shows as saved" $C "select (select s from search_places('time out') s limit 1)->>'saved'" true
expect_error "B can't save A's place" $B "select save_stop('$SID', true)"
expect_empty "A can't read C's saved list" $A "select * from saved_stops"
expect_value "C unsaves" $C "select save_stop('$SID', false); select count(*) from my_saved_stops()" 0
expect_value "C saves again" $C "select save_stop('$SID', true); select count(*) from my_saved_stops()" 1
expect_value "A deletes a postcard's places with it" $A "select count(*) from stops where postcard_id='$P1'" 2
# --- Signed out / anonymous key gets nothing.
expect_error "anon: read postcards" anon "select * from postcards"
expect_error "anon: call feed" anon "select * from feed()"
expect_error "anon: send request" anon "select send_friend_request('alice')"
expect_error "anon: read profiles" anon "select * from profiles"
expect_error "anon: read places" anon "select * from stops"
expect_error "anon: search places" anon "select * from search_places('lisbon')"
# --- Neighbourhood-only rounding happens on the server too.
P2=44444444-4444-4444-4444-444444444444; PH2=55555555-5555-5555-5555-555555555555
expect_value "neighbourhood pin stored rounded" $C "select (create_postcard('$P2','today','x','','','2026-12-01','2026-12-01','[{\"id\":\"$PH2\",\"lat\":40.712776,\"lng\":-74.005974,\"precise\":false,\"taken_at\":\"2026-12-01T10:00:00Z\",\"width\":10,\"height\":10,\"position\":0}]'::jsonb))->'photos'->0->>'lat'" 40.71
# --- Reports: write-only.
expect_value "C can report" $C "select report_content('$P1','','spam'); select 'ok'" ok
expect_error "C can't read reports" $C "select * from reports"
# --- Account deletion removes everything.
expect_value "C blocks A" $C "select block_user('$A'); select 'ok'" ok
expect_empty "after block: A's places gone from C's search" $C "select * from search_places('lisbon')"
expect_empty "after block: A's place gone from C's saved list" $C "select * from my_saved_stops()"
expect_value "C deletes account" $C "select delete_my_account(); select 'ok'" ok
expect_value "C's data is gone" $A "select (select count(*) from profiles where id='$C') + (select count(*) from postcards where author_id='$C')" 0
# --- Catalog guards: must all be empty.
out=$($DB -tA -c "select c.relname from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and not c.relrowsecurity")
[[ -z $out ]] && ok "catalog: no table without RLS" || bad "catalog: tables without RLS" "$out"
out=$($DB -tA -c "select p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private') and p.prosecdef and not exists (select 1 from unnest(coalesce(p.proconfig,'{}')) c where c like 'search_path=%')")
[[ -z $out ]] && ok "catalog: definer functions pin search_path" || bad "catalog: definer without search_path" "$out"
out=$($DB -tA -c "select table_name from information_schema.role_table_grants where grantee='anon' and table_schema='public'")
[[ -z $out ]] && ok "catalog: anon has no table grants" || bad "catalog: anon table grants" "$out"
out=$($DB -tA -c "select distinct routine_name from information_schema.role_routine_grants where grantee in ('anon','PUBLIC') and routine_schema in ('public','private')")
[[ -z $out ]] && ok "catalog: anon/public can't call functions" || bad "catalog: anon/public function grants" "$out"
echo "---- $pass passed, $fail failed"
[[ $fail == 0 ]]
