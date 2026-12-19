# Postcard: what's in the app (overnight build, Dec 19 2026)

Everything below was built and tested in the iPhone 18 Pro simulator, with both the sample year and a real scan of 891 test photos. Items marked **(extra)** go beyond your 13-point list. Each one is self-contained, so it can be removed without breaking the rest. Strike out whatever you don't want and I'll take it out.

## Your 13 points

| # | Ask | Where it lives | Status |
|---|-----|----------------|--------|
| 1 | Smooth city-to-city movement | `Globe/GlobeAnimator.swift`: eased camera that climbs for long flights and stays low for drives | Done |
| 2 | Bigger local radius (Cupertino → SF/Carmel isn't a trip) | `TripEngine` `homeRadiusKm` (default 200 km), plus a Settings slider with Reset | Done. With real data, SF, Carmel and Santa Cruz are no longer trips at 200 km and become trips again at 50 km |
| 3 | Photo previews when confirming | Review sheet: tap a photo for full screen; "Yes, that was me" / "Not me" | Done. The sheet now closes itself once everything is checked |
| 4 | 3D plane, plus a car for drives | `Globe/Vehicles.swift`: plane, car and train models in the app's colours | Done |
| 5 | Drive lines follow roads | `Services/RouteService.swift`: Apple Maps directions, cached on the phone | Done |
| 6 | Explorable globe, every spot tappable | Globe tab: spin, pinch-zoom, tap a pin → fly-to → place page | Done |
| 7 | Tap a spot → its photos; home split by stays | Place page: one section per stay. Photos load from your library and are never copied | Done (7 home stays in the sample, 6 with real data) |
| 8 | Nice home page and navigation | Home: reel hero, highlights, trip carousel; floating 5-tab bar | Done |
| 9 | UI makeover from the reference | Dark plum, glass cards, pill chips, floating tab bar (`Theme.swift`) | Done |
| 10 | Better maps + texture setting | 6 styles: Blue Marble, Natural Relief, City Lights, Pastel Atlas (the playful one), Postcard Plum, Dot Matrix | Done. Switch in Settings or from the globe button in the reel |
| 11 | Research + extra features | `docs/feature-research.md`, plus the extras below | Done |
| 12 | Name "Postcard" + logo | App icon, wordmark, in-app logo, video watermark (the launch screen is still the plain system one) | Done |
| 13 | Smooth, no bugs | Every screen tested on its own; crash fixes listed below | See "Known rough edges" |

## Extras: keep or remove?

- [ ] **Passport tab (extra)**: country stamps (tap one for its places), "X of 195 countries" ring with continents, a calendar of days away, a CO₂ estimate, a "guess your km" game, and a shareable year card image.
- [ ] **Postcard maker (extra)**: from any trip, make a flippable postcard (Classic / Retro / Minimal) with your own photo, a note and an address back, then share it as an image.
- [ ] **Per-trip reels (extra)**: "Play trip" on any trip makes its own video. The ending card shows that trip's km, days, stops and photos. A trip with several cities in one foreign country is titled by the country ("Japan").
- [ ] **Hero polaroids (extra)**: a photo drops onto the globe at each stop in the reel.
- [ ] **Travel personality + highlights (extra)**: "The Globetrotter", "% of the way around the Earth", "% to the Moon" and similar cards on Home.
- [ ] **Smart place names (extra)**: photos are named after the nearest real city (bundled list of 1,944 cities with 300k+ people), not a suburb or ward. So you get "Tokyo", not "Suginami".
- [ ] **Received-photo detection (extra)**: photos from another camera (for example a friend's Samsung) are left out automatically or flagged for review with the reason ("Taken on another device (iPhone 13)").
- [ ] **Train detection (extra)**: fast ground legs without an airport show as a train, with their own icon.

## Fixed during testing

- Crash after tapping "Not me" on a review card (an out-of-range place lookup). All place lookups are now bounds-safe.
- "Not me" did nothing in the sample year.
- Portrait photos spilled out of their grid cells.
- The Passport tab was shifted left by wide continent chips.
- The away-calendar count didn't match Home's "days away".
- The reel preview covered its own controls; it's now a 9:16 card with the controls below it.
- Washed-out glow and thick route lines; lines now scale with zoom.
- Trip reels ended with whole-year stats.
- "1 DAYS" and similar plurals.

## Known rough edges

- Pastel Atlas looks soft when zoomed right in, because it's a low-resolution texture on purpose.
- Home's place label shows the region ("California") rather than the city.
- Video export takes about 10–20 s in the simulator; on a phone it should be similar or faster.
- Road shapes need internet the first time a drive is shown. After that they're cached.

## Testing on your phone

1. Open `App/TravelWrapped.xcodeproj`, choose your iPhone, and press Run (signing is already set to your team).
2. Allow **full** photo access. "Limited" only sees the photos you pick.
3. Things to try:
   - Settings → move "Local area" to 50 km and back. Trips should appear and disappear.
   - Trips → any trip → Play trip → Export video → Save.
   - Globe → tap a pin → photos per stay.
   - Passport → tap a stamp.
   - Settings → "Show the sample year" works without your photos.

## Launch arguments (for development)

`-demo` (sample year), `-tab explore|trips|passport|settings`, `-reel` (open the reel), `-review` (open the review sheet).
Scripts: `tools/sim_run.sh` (build and run in the simulator), `tools/render_frames.sh` (dump reel frames into contact sheets on the Mac).
