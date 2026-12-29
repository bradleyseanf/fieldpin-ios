# Maps

## Choose your map

- [Wayloom](https://apps.garmin.com/apps/608603db-51bb-4feb-8157-151a5f462a45) is a standalone watch app for following, panning and zooming your map. Open it directly from the watch’s app list.
- [Wayloom Workout](https://apps.garmin.com/apps/743b9615-a5d4-4a7c-8662-09d160ec1c02) is a separate data field for viewing a map inside Garmin’s native Run or Walk. See [workout setup](#during-a-garmin-workout).

Install either one or both. Each can draw a GPS trail without Fieldpin or downloaded streets. Fieldpin is the optional iPhone companion for sending streets to either install; each keeps its own offline map.

## Standalone map controls

Open Wayloom outside. The blue position marker and lime trail use your watch’s GPS. The map faces north. Drag or tap to move, use **+** and **−** to zoom and tap the target to recenter. Tap **×** or press Back to exit.

## Save streets offline

These steps are for the standalone Wayloom app.

1. In Fieldpin, open **Maps** and tap **Use my area**. Allow location and wait for the streets to appear.
2. Open Wayloom on your paired watch. Keep your phone nearby with Fieldpin open for the first transfer.
3. When the watch says **Map saved**, you can leave your phone behind. Tap **Update my area** when you arrive somewhere new.

A trail works without downloaded streets. If you saved a map before Fieldpin 1.2, tap **Update my area** once to add street and trail names. With Wayloom 1.3 or newer the name above the scale follows your position, even when you pan. It appears only for a clear GPS match. Some places have no name on the map.

On the watch, tap **Get streets** if no area has been saved or **Update area** outside your map. Keep Fieldpin open on the phone. After a new pairing, use **Send to watch** to authorize that watch. **Remove map** deletes the phone copy. The watch copy is independent.

If you see **Last location** or **Approximate**, allow time for a fresh fix. Open Maps to refresh the temporary iPhone estimate on your saved area. A hollow ring is an estimate. A solid blue dot and **GPS ready** confirm a live watch fix. Only fresh watch positions draw the trail. Sync the watch in Garmin Connect and step outside with a clear view of the sky. Check the watch’s own Run activity if Wayloom cannot get a fix. [Garmin GPS help](https://www8.garmin.com/manuals/webhelp/GUID-2CF5620C-E585-4E0A-9CC3-9565533EEE4D/EN-US/GUID-475E6349-9762-452A-B5B0-43AD12F8F68A.html)

## Automatic map sync

After saving an area, you can turn on **Automatic map sync**. It starts off. Fieldpin checks your current area when you open Maps and can refresh maps older than a week. With **Always** and **Precise Location** enabled for Fieldpin and **Background App Refresh** available, iOS can also wake Fieldpin near the edge of the map or after significant movement, without opening the phone app. This uses the same OpenFreeMap downloads as a manual update. See [privacy](../PRIVACY.md#maps).

Background delivery can be delayed by iOS, especially if you force-quit Fieldpin. Keep Bluetooth on; an open Wayloom map or visible Workout field with Workout map enabled can reconcile a pending transfer without opening Fieldpin. Open **Maps** if iOS prevents a background update. Each install keeps its own area and replaces it only when the new copy is ready. Replacing a map leaves the current walk visible. If you switch sync off, the last map stays available.

## During a Garmin workout

Wayloom Workout works without the standalone Wayloom app. Garmin records your workout and handles any sync to Strava.

1. Install [Wayloom Workout in Connect IQ](https://apps.garmin.com/apps/743b9615-a5d4-4a7c-8662-09d160ec1c02) and sync your watch. If Garmin asks, select **Run** or **Walk**. Your watch adds a map screen to the selected activities.
2. Scroll to the map during your activity. The GPS trail works without a phone.
3. For streets, save your area in Fieldpin’s **Maps** and turn on **Watch → Wayloom Workout → Workout map**. Keep the map visible near your iPhone until Fieldpin says **Map synced**.

### Map screen missing?

On your watch, open **Run or Walk → Settings → Data Screens → Add New**. Choose a one-field layout, tap the field and select **Connect IQ Fields → Wayloom Workout**. Repeat once for each activity missing a map. Menu names vary by watch. [Garmin’s data field guide](https://support.garmin.com/en-US/?faq=gyywAozBuAAGlvfzvR9VZ8)

Fieldpin shows these steps under **Watch → Wayloom Workout → Map screen missing?** and **Maps → Map options → Workout map**. The switch sends streets to the field. Turning it off leaves the saved copy on your watch.

## Map data

When you save or refresh your area, your phone requests a small group of public tiles from [OpenFreeMap](https://openfreemap.org/). The service sees the approximate area and your IP address. Fieldpin simplifies streets, paths and water and matches available names locally. The downloaded area is intended for orientation. It can omit details and does not calculate directions to destinations. Map data © [OpenMapTiles](https://openmaptiles.org/) © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), [ODbL 1.0](../licenses/ODbL-1.0.txt).

## Optional planned routes

Planned routes are for the standalone Wayloom app. For a specific course with turn cues, open **Maps → Map options → Planned routes** and choose **Import GPX** under Route options.

For a planned course, Fieldpin accepts a single continuous GPX track or route up to 5 MB and 30,000 points. It keeps the shape and infers significant bends. Shorten unusually large or complex courses. The watch keeps up to three personal routes.

You may supply an offline map with the route. Choose an OpenStreetMap XML export with nodes before ways, or a local JSON export with an `elements` array of ways containing `tags` and inline `geometry` coordinates. The file must cover the route and fit in 10 MB. Only a selection of nearby streets, paths and water survives simplification. Without that file you still get directions along the line.

Choose **Send to watch**, then **Receive route** in the Wayloom menu. Keep the app open. Fieldpin closes the offer after five minutes or when you leave the screen. Check the course before relying on it. There is no automatic rerouting or guarantee that a path is open, legal or safe.

## Test data and license

The app ships without example routes. The [Reservoir loop](example/Reservoir%20loop.gpx) and [complete simplified geometry](example/Reservoir.json) show a public route in Central Park, New York. These files and the resulting example database are © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), extracted 27 December 2026, under the [ODbL 1.0](../licenses/ODbL-1.0.txt). The route follows ways 179679714, 179679732, 179679751 and 179679748.

The origin uses millionths of a degree. Each point stores integer meters east and south. Layer kinds 1 to 4 represent paths, streets, water and major roads. The binary watch version is generated by [FieldpinKit](../Kit/Sources/FieldpinKit/Trail.swift).

For a local Mac conversion, open Terminal in `Kit` and run `swift run wayloom-pack "course.gpx" output-folder`. A local map file can be the last argument. Keep personal routes outside the source tree.
