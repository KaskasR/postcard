# tools

## make_test_photos.swift: fake 2026 camera roll

```sh
swift tools/make_test_photos.swift /path/to/outdir
xcrun simctl addmedia <UDID> /path/to/outdir/IMG_*.JPG   # batch in groups of ~100
```

The script writes 891 JPEGs (720x960, quality 0.7, about 40 KB each) named `IMG_0001.JPG`… in
chronological order, plus a `manifest.csv` with the ground truth for every file (UTC and local time,
offset, place, coordinates, speed, make/model and a scenario tag). The output is deterministic
(fixed seed). Every photo has:

- EXIF `DateTimeOriginal`/`DateTimeDigitized` in the place's local time, plus `OffsetTime*`
  (DST is handled, e.g. `-08:00` in Feb and `-07:00` in Apr)
- GPS lat/lon/altitude, UTC `DateStamp`/`TimeStamp`, and `Speed` in km/h for in-transit shots
- TIFF `Make`/`Model` (the owner uses `Apple iPhone 16`)

After `simctl addmedia`, PhotoKit's `creationDate`, `location`, the time zone offset and the
camera make/model all match the manifest (checked against `Photos.sqlite`).

### Scenario

Home is **Cupertino, CA (37.3230, -122.0322)**. Most days from Jan 1 to Dec 18 have 2–5 photos taken
between 08:00 and 22:00, positioned up to 3 km from the place. About 25% of days have no photos.
Some ordinary days include an errand in Palo Alto or San Jose, which still counts as the home area.

| Dates (local) | What | Expected |
|---|---|---|
| Jan 24, Jun 13, Sep 5 | San Francisco day trips | **not** a trip |
| May 16–17 (Sat–Sun) | Carmel-by-the-Sea overnight weekend | **not** a trip |
| Aug 15 | Santa Cruz day trip | **not** a trip |
| Feb 12–16 | **Trip 1**: flight to New York. Feb 12 has an in-flight photo at 39.5, -98, 10,900 m, 850 km/h | trip |
| Apr 3–6 | **Trip 2**: drive to Los Angeles on I-5 (Kettleman City and Lebec photos at about 105 km/h), Santa Monica on Apr 5, drive back Apr 6 | trip (by car) |
| Jul 18–25 | **Trip 3**: flight to Honolulu, with Maui on Jul 22–23 (inter-island flight) | trip (multi-stop) |
| Oct 8–20 | **Trip 4**: Japan (+09:00). Tokyo Oct 8–12, Shinkansen on Oct 13 (2 photos at about 280 km/h), Kyoto Oct 13–16, Osaka Oct 17–19, flight home Oct 20 (SFO photo on the evening of Oct 7 PDT) | trip (multi-city, by train) |
| Dec 12–15 | **Trip 5**: drive to Lake Tahoe (about 1,900 m) | trip |
| Mar 10, 14:00 PDT | One photo located in **Paris** (`samsung SM-S928B`), taken 22:00 local in Paris (+01:00). The owner's own Cupertino photos that day are at about 09:12, 11:48, 16:25 and 19:50 | **flag** as not mine (received) |
| Aug 3, 14:00 CST | One photo in **Mexico City** (`Apple iPhone 13`, a different device). The owner has no photos within 12 hours either side | **flag** as doubtful |

Expected outcome: home = Cupertino, exactly **5 trips** (New York, Los Angeles, Hawaii, Japan,
Lake Tahoe), SF/Carmel/Santa Cruz are not trips, and the Paris and Mexico City photos are flagged
and not turned into trips.

Use `grep <tag> manifest.csv` to find the photos for a scenario. Tags: `local`, `sf-daytrip`,
`carmel-weekend`, `santacruz-daytrip`, `trip1-nyc` … `trip5-tahoe`, `received-paris`, and
`doubtful-mexicocity`.
