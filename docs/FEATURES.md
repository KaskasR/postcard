# Postcard: what's in the app (round 4, Dec 20 2026)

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

## Round 4.1 (after your phone test: crashes and the map)

- **Reel music crash fixed.** Two of the soundtrack's volume fades could overlap, and Apple's audio code kills the app when that happens. It hit about 9% of song, start and length combinations, including whenever the song looped and its last piece was under ~2.6 s. Fades are now planned so they can't overlap (`SoundtrackPlan`), and tested against Apple's audio code for every combination.
- **A smooth map.** Profiling showed two thirds of the main thread going to Apple Maps' built-in photo grouping, which rebuilt the photo stacks on every frame of a pan or pinch. The app now groups photos itself (`PhotoClusters`), once per zoom step. In the same gestures the main thread does ~18× less work, and the ~0.3 s freezes are gone. Pins use the thumbnail already on the phone (no iCloud wait), and their shadows are no longer recalculated every frame.
- **Lines thin out as you zoom in.** Full width at continent scale, down to a faint hairline inside a city.
- **Trip tags.** Every place a trip took you has a tag (flag and name) under its photos. Tap it for all that place's photos. Tags that would overlap merge ("Honolulu +1"), and tapping a merged tag zooms in until they split.
- **3D flight arcs.** Flights rise off the globe again, like in the videos, with a faint shadow on the ground. MapKit can't draw in the air, so a layer over the map redraws the arcs every frame from a model of the map's 3D camera (`GlobeCamera`). That model matches where Apple's map puts each flight's ends to within 0.01 pt. On the flat map, the arcs lift up the screen.

## Round 4 (Globetrotter-style map, All years, Wrapped, music, cover)

- **Globe tab is now a photo map** (Apple Maps), like Globetrotter's:
  - your photos sit where each was actually taken, as polaroids with a count badge;
  - nearby photos stack together and split apart as you zoom in;
  - zoom is smooth from the whole globe down to street level.
- **Map controls.**
  - **Line button:** travel lines on or off.
  - **Globe/map button:** switches between the 3D satellite globe and a flat map; each remembers its own look.
  - **Look sheet:** Satellite, Satellite + names, Night map, Day map; line colours; separate flight arcs.
  - **List button:** your places, and tapping one flies there.
- **Lines on the map.** They are drawn under the photos and finer on the globe. Flights bow apart so they don't overlap, and drives follow the real road.
- **Tapping a photo stack** opens its photos, titled by where most of them were ("Austin and 1 more place nearby"), with Zoom in.
- **The SceneKit globe looks are kept, in the videos.** The research agent found they can't be put onto Apple's map (custom tiles only work on the flat map), so the photo map uses Apple's looks and the videos keep Blue Marble, City Lights and the rest (Customise → Map).
- **All years** is at the top of the year menu.
  - Home becomes "All my travels" with an all-time reel; Trips, Globe and Passport cover everything; dates show their year.
  - Edits you make there are saved back to the year each photo belongs to, so single years stay right.
  - The trip engine now copes with years of no photos: a long gap ends a trip, and an old year holding only holiday photos still reads as a trip, not as a move. 1 new engine test (29 total).
- **Wrapped, in Passport.**
  - **Photo streak:** your current streak, or the year's longest, with the record beside it.
  - **Landmarks collected:** a slowly turning 3D Apple Maps view of each landmark you photographed, with prev/next, photos and "View list".
  - **Photos over the years:** a bar per year; tap one to open that year.
- **Music on your video**, the Instagram way:
  - Tap Music under the video. You can search, or browse Trending (Apple Music's current chart), Travel or Chill, and tap ▶ to preview.
  - Picking a song opens "Choose the part": slide the song under the window, which is as long as your video. The chosen part loops while you choose.
  - "No music" is at the top of the list.
  - The music follows play, pause, scrubbing and restart. It is in the export too, fading in, fading out at the end, and crossfading if the video is longer than the 30-second preview.
  - Each video (the year's, each trip's) keeps its own song.
- **Cover photo.**
  - Choose one from your camera roll with Cover on the Home card, or in the video's Customise.
  - It shows on Home and opens the video as a polaroid with the title.
  - "Use the automatic cover" goes back to the first trip's photo.

### About the music
Songs are Apple's 30-second iTunes previews, labelled "Song previews courtesy of iTunes", with a "Listen on Apple Music" link. Apple's terms say previews are for promoting the song and not for mixing into videos you share. You chose this option knowing that; before a public release, switch to a licensed source (for example a royalty-free library) or ask Apple.

## Round 3 (after your second phone test)

- **Globe tab options trimmed.** Its sheet is now "Globe look": map, colours and Separate flight arcs. Speed, vehicles and the video extras only appear in the video's Customise.
- **Repeat drives brighten one road.** Flights still get an arc per journey (when Separate flight arcs is on). A drive, train or boat taken more than once stays one line that gets a little brighter each time; the way back reuses the way out's road so they lie exactly on top of each other. Same on the globe and in videos.
- **Edits are kept per year.** Removed trips and stops, confirmed photos, transport choices and picked photos are saved for each year, so switching 2026 → 2025 → 2026 keeps everything.
- **Bigger place names, never overlapping.** About 1.5× larger. When two would touch, the less important one fades out (the place you tapped first, then home, then the places you visited most) and comes back as you zoom in. Names grow a little when you zoom in.
- **Change video photo** is now a full-width button with a preview of the current photo, and the trip's picture (trips list, trip page, Home, postcards) follows your choice.
- **Stray photos no longer split trips.** A friend's photo from home (or anywhere) in the middle of a trip:
  - if it's physically impossible (you were in Kyoto just before and after), it's left out without asking;
  - if it's possible but unlikely, it's held out of the trip and shown on the trip page: "Not me" removes it, "I was home" splits the trip;
  - if it's believable and did split the trip, the first half shows "One trip with the next? Join" (only when the stay at home is at most 3 days with 5 photos or fewer). Join puts those home photos in Removed; restoring them splits the trips again.
  - Undoing a "Not me" on a doubtful stop now puts it back exactly as it was (asking again), instead of confirming it.
  - Also fixed in the engine: strays in a row, strays at a trip's start or end, duplicates, and New Year trip dates. 13 new engine tests (28 total).
- **Island hops are flights.** When Apple Maps says there's no road (Honolulu → Maui), a "drive" becomes a flight (a boat for crossings under 120 km). Your own transport choice always wins.
- **No two places share a name.** Places that would both read "Hawaii" use their city names (Honolulu, Kula) on the globe, in trips and in videos.
- **Play button** turns back into Play at the end of a video.
- **Photos that can't download** (phone out of space) fall back to the small preview already on the phone.

### Your second log
- "Failed to decode image / 3303": one photo couldn't be read, most likely because the phone is nearly full. Covered by the fallback above.
- "Modifying state during view update": could not be reproduced in the simulator after going through every screen with the log open.
- Haptics, context-menu, "assetsd was interrupted" and the rest: iOS messages, not the app.

### Known limits
- A stray dated a few hours after your last photo at home, in the country you're travelling to, can still add an early stop (it looks the same as your own photo with a wrong clock).
- A lone home photo between two separate trips can be flagged "only one photo here"; answering "Not me" to that joins the two trips.

## Fixes after your phone test (round 2.1)

- **Trips in "Edit trips" (from the video) couldn't be opened, nor could Removed.** The sheet had no navigation targets (the log's "no matching navigationDestination"). They now live on the editor itself, so it works in the tab and in the sheet.
- **Removed trips really are gone.** Removing a trip now also sets aside that trip's in-transit photos, so no smaller "ghost" trip can be left behind. An engine test checks that the trip, its places and countries disappear and other trips stay. Checked in the simulator: trips, countries, days away, the globe and the video all update.
- **The Play button's breathing animation is gone.**
- **Globe tab customise.** The same Customise sheet (map, colours, separate trails and the video options) is on the Globe tab, shared with the video. The globe now uses your colours and draws separate trails. Changing the map style on the Globe tab also works now; before, it didn't update until a relaunch.
- **Close-ups split across the screen.** Two causes: big close-ups were made of 4 tiles, and the fetch gave up after 20 s, so on a slow connection some tiles were missing (half detailed, half globe); and the size was an estimate. Now each close-up is one tile, sized from every frame the camera actually sees, fetched in parallel, and only shown while the whole frame is inside it. Checked frame by frame on drives and trains in four map styles.
- **Close-ups from the old map style** could show briefly after switching styles.
- **Same place labelled twice** (Austin → Houston → Austin showed two "Austin" pills).
- **Log warnings:** "type for key … is switching from int to float" fixed. The rest of that log is iOS system noise (Maps/telemetry, debug dylib, sandbox) and not from Postcard. "Disk space is very low" means iCloud couldn't download your full-size photos because the phone is nearly full, so some stop photos can't show until there's space.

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

`-demo` (sample year: one doubtful stop to review, plus a friend's Lisbon photo the app leaves out by itself), `-demoStrays` (with `-demo`: a held stray in the Mexico City trip and a split Colorado trip to Join), `-tab explore|trips|passport|settings`, `-reel`, `-review`.
Scripts: `tools/sim_run.sh` (simulator), `tools/render_frames.sh <outdir> [-times 1.0,2.5] [-palette sunset] [-vehicleSet toy] [-noTrails] [-noPatches] [-legs 4-7]` (video frames on the Mac), `tools/render_vehicles.sh` (vehicle set sheets).
