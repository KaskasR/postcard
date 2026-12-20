# Postcard: what's in the app (round 2, Dec 19 2026)

Everything below was built and tested: frame-by-frame renders of the video on the Mac, the full app in the iPhone 18 Pro simulator (editing, review, customise, export and Save to Photos), and 14 engine tests (`swift test`). All the extras from round 1 are kept.

## Round 2: your list

| Ask | What you get | Where it lives |
|-----|--------------|----------------|
| Home label shows the city | Home now reads "Austin", not "Texas" | `TripEngine.label(for:)` |
| Video speed | Relaxed / Normal / Quick / Rapid, from the speed chip under the video or in Customise. Normal is about a quarter shorter than before; Rapid is roughly twice as fast. The video keeps your place when you change speed | `ReelOptions.Pace` |
| Photo at each stop | Polaroid on arrival, now with its own toggle. Choose the photo per stop (trip → **Video photo**, or long-press a photo → **Show in video**). The chosen photo is starred. "Sometimes shows, sometimes not" was the stop being too short for the photo to load and fade in: stops with a photo now get a guaranteed hold | `Screens/Trips.swift`, `Story.swift` |
| Edit trips after the video | **Edit trips** under the video, or the Trips tab. Swipe a trip → **Not my trip** (or long-press, or the button at the bottom of a trip). **Undo** toast for 5 s. **Removed (N)** at the bottom of the list: everything removed, including "Not me" from review, with **Restore**. Each leg has a "How did you get there?" chip (Plane / Train / Car / Boat), including the flight home. ⋯ on a stop → **Remove this stop**. Edits apply everywhere: stats, globe, passport and video | `Screens/Trips.swift`, `AppModel.swift` |
| Review bug (a confirmed stop came back) | Fixed. Confirmed photos now count as yours in every re-analysis, a stop leaves the queue the moment you answer, and late results from an older analysis are thrown away. Tested in the simulator with two doubtful stops (yes on one, no on the other) and covered by an engine test | `TripEngine`, `AppModel.reviewQueue` |
| Vehicles take off and land smoothly | The vehicle grows out of the stop it leaves and shrinks to nothing as it arrives (smootherstep over the first and last 20% of the leg), so it no longer stops like a crash. Checked every 0.1 s across a flight | `GlobeAnimator.growth` |
| Date on the video | A small split-flap "departures board" (14 · MAR · 2026) whose tiles flip as days pass, with a sun or moon dial for the time of day. Toggle: **Date ticker** | `ReelHUD.swift` `DateTicker` |
| Separate trails | Every journey draws its own line, even repeats and the way back, each bowed slightly apart. Toggle: **Separate trails** | `ReelDirector` |
| More customisation | Customise sheet over the live preview: speed, 6 maps, 5 colour palettes (Postcard, Sunset, Lagoon, Aurora, Moonlight), 4 vehicle sets (Jetset, Toybox, Origami, Vintage), and toggles. Every palette is pastel on dark and every set uses the same soft materials, so any combination stays on theme | `Screens/ReelCustomize.swift`, `ReelOptions.swift`, `Globe/Vehicles*.swift` |
| New-country glow | The first time the video enters a country, a spark runs both ways round its border from where you land, the outline flashes softly, then fades (about 2.5 s in all). Later visits don't light up. Toggle: **New country glow** | `Globe/CountryTrace.swift`, `Resources/borders.json` |
| Close zoom for short trips | Short ground legs zoom in close over sharp Apple Maps imagery (satellite for Blue Marble and Relief; muted light or dark maps for the other styles). Square, feathered tiles bigger than the view, faded in by camera distance, so there's no visible circle or edge. The same imagery goes into the export. The video credits "Close-up maps © Apple" | `Globe/MapPatches.swift` |
| Place pins on the map | "🇬🇧 London" pills pinned to the place (2D overlay, so they stay sharp at any zoom). The new place pops in, the previous one steps back, the one before fades out, so at most two are clear at once. Pins keep clear of the km counter and flip below their dot when they'd collide | `ReelDirector.overlay`, `ReelHUD` |
| Microinteractions | Sliding tab-bar highlight with a symbol bounce and haptic, press-down on cards and buttons, count-up numbers, carousel cards that ease at the edges, a gently breathing Play button, passport stamps that "thunk" in, success haptics on export and save, staggered list entry. All respect Reduce Motion | `Theme/Components.swift` (`Motion`, `PressScaleStyle`) |

## Bugs found and fixed while testing round 2

- Route tubes were drawn inside out, so up close lines looked hollow and doubled. This was also behind the earlier close-zoom attempt not looking smooth.
- Trail colours were washed out to near white (sRGB vs linear vertex colours), so palettes looked the same.
- Scrubbing a paused video moved the globe but not the overlay.
- Trip reels with several countries were titled by the first city; they now match the trips list ("London · Paris · Rome").
- Stamp colours changed on every launch; the first stamp could stay invisible.
- An old undo toast could reappear later.

## Privacy

Settings now says that the areas you travelled are sent to Apple Maps (no photos, no account) to draw road routes and close-up maps. Credits list Apple Maps imagery and the Natural Earth borders.

## Known rough edges

- Pastel Atlas looks soft when zoomed right in (a low-resolution texture on purpose).
- Close-up maps need internet the first time a video with short trips is shown. If they can't be fetched, the video still works, just softer up close. They're cached afterwards.
- Apple's satellite imagery is a slightly lighter green than Blue Marble. The tiles are feathered, but you may notice the shift as the camera zooms in.
- Video export takes about a minute in the simulator for a 40-second year.

## Testing on your phone

1. Open `App/TravelWrapped.xcodeproj`, choose your iPhone, and press Run.
2. Allow **full** photo access.
3. Things to try:
   - Home → Play → the speed chip, then **Customise** (try Sunset + Toybox).
   - **Edit trips** → swipe a trip → Undo; then Removed → Restore.
   - Open a trip → change a leg's transport → **Video photo** → Play trip.
   - Export video → Save.

## Launch arguments (for development)

`-demo` (sample year, now with two doubtful stops), `-tab explore|trips|passport|settings`, `-reel`, `-review`.
Scripts: `tools/sim_run.sh` (simulator), `tools/render_frames.sh <outdir> [-times 1.0,2.5] [-palette sunset] [-vehicleSet toy] [-noTrails] [-noPatches] [-legs 4-7]` (video frames on the Mac), `tools/render_vehicles.sh` (vehicle set sheets).
