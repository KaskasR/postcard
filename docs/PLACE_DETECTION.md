# Finding the exact place: how Postcard works out which restaurant, shop or hotel you were at

Written December 2026. Prices are list prices found then; check them again before paying for anything.

## The short answer

Do it **on the phone, for free**, and only pay for an outside lookup in the rare close calls, and only if we decide later that it's worth it.

- The phone already knows a lot: where each photo was taken and how sure the GPS was, what the photo shows (a bowl of ramen, a hotel bed, a museum hall), and any text in it (the shop sign, the menu, a receipt, in Japanese too).
- Apple Maps gives a free list of places near each stop.
- A scoring step weighs all of that and says "Ichiran, 92% sure" or "Sushi Midori or Uobei, not sure".
- Sure answers are filled in automatically. Close calls become one tap: "Were you at X?" Yes / one of these / somewhere else.
- Every answer is remembered, so the app gets better for that person (and later, from friends' answers at the same spot).

Cost for us: **$0 per user** with the on-device version that is now built. Optional paid backup for close calls: roughly **$0.10 to $0.60 per 1,000 users per month** at small scale (see "Costs").

## Why it's hard in places like Tokyo

Phone GPS in a city is usually off by 10 to 40 metres, and tall buildings push all the photos from one meal the same wrong way. In Shibuya, six restaurants can sit inside 40 metres, often stacked on different floors of one building. So "the closest pin on the map" is right only about half the time (52% in our test below). Location alone can't do it; the other clues are what make it work.

## The clues, and how much each one helps

| Clue | Where it comes from | Cost | How much it helps |
|---|---|---|---|
| Where the photos were taken, and how accurate the GPS was | The photo itself (PhotoKit gives an accuracy in metres) | Free | Narrows it to a block. Alone: ~50% right in dense areas |
| How long you stayed | Time from first to last photo in the group | Free | Tells a 2-minute shop stop from a 90-minute dinner |
| Time of day | Photo time | Free | Bars at 11 pm, cafes at 10 am, lunch at 1 pm |
| What the photo shows | Apple Vision scene labels, on the phone | Free | Food vs shop vs museum vs hotel room. Big help when neighbours are different kinds |
| Text in the photo | Apple Vision text reading, on the phone, reads Japanese, Chinese, Korean and European languages | Free | The strongest clue. A sign or menu with the name settles it |
| Where you slept | Last photo at night and first photo next morning in the same spot | Free | Finds the hotel almost every time |
| Your past answers | Saved on the phone | Free | Your usual café wins close calls |
| Friends' answers at the same spot | Our server (later) | Nearly free | Strong once friends use the app; not built yet |

## Options compared

| Option | What it is | Price | Japan coverage | Privacy | Verdict |
|---|---|---|---|---|---|
| **Apple Maps nearby places** (MapKit `MKLocalPointsOfInterestRequest`) | List of places around a point, from the phone | Free, no key. Apple slows apps that ask too fast (roughly a few dozen requests a minute), so we space requests and cache answers | Good for chains, sights, hotels, stations; misses some tiny independent restaurants | Only a map position is sent to Apple | **Use (built)** |
| **Apple Vision** scene labels + text reading | Built into iOS | Free | Text reading supports Japanese | Runs on the phone | **Use (built)** |
| **Apple's on-device AI** (Foundation Models, iOS 26+, newer iPhones only) | Small language model on the phone | Free | n/a | On the phone | Not needed: a simple scoring formula does this job better and works on every phone. Could later write nicer summaries ("Ramen lunch in Shibuya") |
| **Google Places API (New)** Nearby Search | Google's place database | ~$32 per 1,000 lookups after 5,000 free per month (Pro tier) | Best coverage in Japan, including small restaurants | Must go through our server (keys can't ship in the app); send only a rounded position | Best paid backup for close calls. Not enabled |
| **Foursquare Places** | Foursquare's place database | Free up to about 10,000 calls a month, then ~$15 per 1,000 | Good, especially food and nightlife | Same as Google | Cheaper paid backup. Not enabled |
| **Apple Maps Server API** | Apple Maps from a server | Free daily allowance with a developer account | Same data as on the phone | Server side | No benefit over the free on-phone lookup |
| **OpenStreetMap / Overture** | Open map data, download once | Free (hosting costs only) | Patchy for small Japanese restaurants | We host it | Not worth it now |
| **Cloud vision AI** (for example Claude Haiku 5.5, $0.10 per million input tokens) | Send a photo, ask "which of these places is this?" | About $0.0002 per photo (a 1,000-pixel photo is ~1,300 tokens) | Very good at reading signs and menus | The photo leaves the phone, so only with an explicit opt-in | Possible later for the hardest cases, opt-in only. Not built |

## What we measured

A test in the code (`Tests/TripCoreTests/PlaceDetectionTests.swift`) builds a fake but realistic Shibuya block: six restaurants within 40 m, plus a café, a bar, two shops and a hotel. It then makes 800 fake visits with GPS errors like real phones (a shared 15 m drift plus jitter), realistic times, scene labels, and a sign readable in 25% of photos. Results:

| Situation | Right first guess | Right in top 3 | Closest pin (old way) | Filled in automatically | Of those, right |
|---|---|---|---|---|---|
| Typical (a sign in 1 of 4 photos) | 86% | 97% | 52% | 66% | 100% |
| No readable signs at all | 72% | 94% | 52% | 29% | 100% |
| Bad GPS (30 m drift) | 78% | 90% | 28% | 64% | 99% |

What this means: about two out of three stops fill themselves in, and those are essentially always right. The rest are one tap, because the right place is in the top three over 90% of the time.

Honest caveats:
- These are made-up visits. Real photos will be messier (Apple Maps not listing the place at all, restaurants on the 5th floor, food photos with no sign). Expect real numbers somewhat lower; the place to check is the "matched automatically" count on real trips.
- If Apple Maps doesn't list the restaurant, no amount of scoring can pick it. That's the gap a paid backup (Google or Foursquare) would close, for close calls only.
- The demo year in the app has fake photos (no signs, no scenes), so it shows mostly "to check" cards. That's expected.

## Costs

- **What's built now:** $0. Everything runs on the phone; Apple Maps lookups are free.
- **If we add the paid backup** (Foursquare or Google, only when the phone is unsure and Apple Maps found nothing convincing):
  - A typical trip has ~25 stops; about 1 in 4 would need a lookup, and each area is cached, so about 5 lookups per trip.
  - A typical user posts maybe 2 to 4 trips a year, so around 1 to 2 lookups a month.
  - Per 1,000 users: ~1,500 lookups a month. That fits inside Foursquare's free allowance (and Google's 5,000 free); beyond that it's about **$0.02 to $0.05 per user per year**.
  - Importing many past trips at once (say 20 trips) is a one-off ~100 lookups per user: ~$1.50 to $3 per 1,000 users on Foursquare's paid rate, $3 on Google.
- **Cloud photo AI, opt-in only:** at ~$0.0002 per photo, 3 photos per close-call stop, ~6 close calls per trip: about **$0.004 per trip**, or ~$4 per 1,000 trips.

## Privacy

- Photos are read on the phone. They never leave it for place detection.
- Apple Maps receives only a map position (rounded to about 50 m by our cache), nothing about the person.
- Any paid backup must go through our own server (never a key inside the app), and send only the rounded position. No name, email, user id or photo.
- A cloud photo AI step would only ever run after the person says yes, for that trip.
- Answers (which place, rating, tip) are saved on the phone only. Sharing them with friends is a later, separate step.

## How it's built

Pure logic, with tests, in `Sources/TripCore/PlaceDetection.swift`:
- `StopFinder` groups a trip's photos into stops (a new stop after 40 minutes or ~90 m), works out time spent, and finds where you slept (late-night and next-morning photos in the same spot).
- `NameMatcher` compares text from photos with place names in any script: full-width letters, katakana and hiragana, accents, romaji vs kana, small reading mistakes. Generic words ("ramen", "sushi", "hotel", ラーメン) don't count, so a menu saying ラーメン doesn't pick a random ramen shop.
- `PlaceScorer` combines the clues into a probability for each nearby place plus "somewhere else", and decides when it's sure enough to fill in (72% or more, and well ahead of the next).

Phone parts in `App/TravelWrapped/Places/`:
- `PlaceLookup.swift`: Apple Maps nearby places, cached on disk, requests spaced out, ignores parking lots, ATMs and the like. Also the "Somewhere else" search. Holds the switched-off `RemotePlaceResolver` slot for a future paid backup.
- `PhotoSignals.swift`: GPS accuracy, scene labels and text reading with Apple Vision, on the phone, using only photos already on the device.
- `StopDetective.swift`: runs it all for a trip, saves answers as a file per trip.
- `ReviewStopsView.swift`: the "Review stops" screen, opened from a trip's page.

## Next steps worth doing

1. Try it on a real trip in a dense city and look at the "matched automatically" count and any wrong auto-fills.
2. Add friends' confirmations at the same spot as a clue when the social features share places.
3. If many stops end with "No places listed nearby" or the right place missing, add the Foursquare backup on our server for those stops only.
