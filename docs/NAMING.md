# Names: Sidetrack and Aura

The app is called **Sidetrack**. Until 2027-01-01 its working name was Aura. Older specs, plans and
evidence under `docs/` say Aura; they are history and stay as written.

Code, folders and targets move to the new name in one rename (ROH-301). Until that merges,
`Aura/`, `AuraCore`, `AuraKit` and the `Aura` scheme are still the real names, and the docs use
them wherever they mean the code.

## Names that stay Aura

Each of these is stored on phones, in iCloud or at Apple, so changing one loses data or breaks an
install. Do not include them in a search and replace.

| Name | Why it stays |
|---|---|
| Bundle IDs `com.rohunjoseph.aura` and `.AuraWidgets` | They identify the app. A new ID is a different app: no updates, no existing data. |
| iCloud container `iCloud.com.rohunjoseph.aura`, and the key-value store ID | Synced rides, saved places and settings live there. |
| App group `group.app.aura.ios` | The app and its widgets share data through it. |
| The `aura://` link scheme | Invites already sent and widgets on installed builds use it. Another scheme can be added next to it. |
| Widget kinds `app.aura.widgets.lastRide` and `.weeklyGoal` | A changed kind removes the widget from Home Screens. |
| Settings key `auraDidCompleteOnboarding` | Riders would see the first-run screen again. UI tests pass the same key as a launch argument. |
| Map style value `auraTerrain` | Stored on the phone and synced. The Swift case can be renamed if its raw value is kept. |
| Offline map region `aura.pittsburgh` | The downloaded map is found by this ID. |
| Terrain picture ID `aura-terrain-v…` | Cached map pictures are keyed by it. |
| The Supabase project `aura` | It is only a label, and the app reaches the project by its address. |
| Provisioning profile names | They exist in the Apple account and in each Mac's local signing file. |

SwiftData model names (`RideRecord`, `SavedPlaceRecord`, `SeenGemRecord`) never said Aura. They
must not change either: CloudKit derives its record types from them.
