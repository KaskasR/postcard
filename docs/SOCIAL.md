# Postcard friends: how it works, and how it grows

## Today

- **Server:** Supabase project `postcard` (Free plan, us-east-2). Schema and every rule live in
  `supabase/migrations/`. Apply new migrations in order; never edit an applied one.
- **Accounts:** one-tap email link (no passwords). The link opens the app at `postcard://auth`.
  Sign in with Apple is switched on on the server, but the app doesn't show it yet: it needs a
  paid Apple Developer account. Once there is one, add the "Sign in with Apple" capability and
  show the button (the client code, `SupabaseClient.signInWithApple`, is ready).
- **Privacy:** row-level security on every table, and helper functions in a schema the API can't
  reach. Photos are in one private bucket, one folder per person, and are only reachable through
  links that expire after an hour, made only for friends. Photos are redrawn on the phone before
  upload, so no hidden location or camera data leaves it. "Neighbourhood only" rounds pins to
  about 1 km on the phone, and the server rounds them again.
- **Tests:** `supabase/tests/run.sh` runs 64 attack checks against a local Postgres.
  `python3 -I supabase/tests/hosted.py` runs 52 against the real server with throwaway
  accounts, and deletes them afterwards. Keys come from `.secrets/` (never committed).

## Trip guides (added 2026-12-22)

- **Posting:** a trip's "Review stops" screen has "Share N places as a guide". It posts a trip
  postcard with one photo per place and the places themselves (name, kind, rating, tip). Unrated
  subway stops and tunnels start unticked.
- **Arrivals** opens on a map of friends' latest postcards (List is one tap away and remembered).
  Guides draw their route; "Travelling now" shows a friend whose trip is under two days old.
- **Guides** play as a trip (the map flies place to place), group places as Eat / See / Stay /
  Shop / Night, and every place can be saved or opened in Apple Maps.
- **Places** (Arrivals → Places, or the bookmark on You) searches every friend's places by city or
  name, and holds your saved list.
- **Server:** `supabase/migrations/0003_guides.sql` adds `stops` and `saved_stops`, readable only
  through the same friends-only rule as postcards. Places are only written by `set_stops`, for
  your own postcards. Tests: 86 local checks, 64 on the real server.

## Known limits on the Free plan

| Limit | What it means | When to act |
|---|---|---|
| Sign-in emails: about 2 per hour, from Supabase's shared sender | Fine for you and a few friends testing | Before inviting more than a handful of people: add a custom email sender (Resend has a free tier) under Authentication → Emails → SMTP, then raise the limit |
| 500 MB database, 1 GB photo storage, 5 GB transfer a month | About 10,000 postcards' photos at the current sizes (~150 KB full + ~30 KB thumbnail) | Watch Settings → Usage; Pro is $25/month for 8 GB / 100 GB |
| Free projects pause after a week without use | The app shows "couldn't reach Postcard" | Open the dashboard and press Restore, or move to Pro once people use it daily |

## Built to grow

- **Feed paging** uses the time of the last postcard seen (keyset paging), never page numbers,
  so it stays fast however many postcards there are. Indexes cover every query the app makes.
- **Thumbnails** (480 px) are used in grids, maps and bubbles; the full photo (1600 px) only
  loads when opened. Photos are cached on the phone by path, so scrolling back costs nothing.
- **One folder per person** in storage makes account deletion and exports one call.
- **The app only talks to the server through `SocialService`.** Moving parts of the backend
  later (a CDN for photos, a separate feed service) changes one file, not the screens.
- **Rate limits** live in the database (friend requests, invites, postcards and reports per
  day), so a misbehaving client can't flood anyone.

## Next steps as it grows

1. **Custom email sender** (above): the first thing to do before a wider launch.
2. **Push notifications** instead of the 45-second refresh while Arrivals is open: a database
   webhook on new postcards, reactions and requests calls an Edge Function that sends APNs
   pushes. Needs a paid Apple Developer account for the push key.
3. **Image CDN:** at thousands of daily users, serve photos through Supabase's image
   transformation/CDN (Pro) and request sizes per screen.
4. **Feed fan-out:** the feed is computed on read (friends' postcards by time). That is right
   up to tens of thousands of users with ~100 friends each. Past that, add a `feed_items` table
   filled on write by a trigger, and read from it.
5. **Moderation:** reports land in `public.reports`. Check them in the dashboard's Table Editor;
   at scale, add an admin screen or an Edge Function that emails you each new report.
6. **Backups:** Pro includes daily backups. Before real users, move to Pro or schedule
   `pg_dump` exports.
