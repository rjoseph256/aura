# Names: Sidetrack and Aura

The app is called **Sidetrack**. Until 2027-01-01 its working name was Aura. Older specs, plans and
evidence under `docs/` say Aura; they are history and stay as written.

Code, folders and targets moved to the new name in one rename (ROH-301): `Aura/` became
`Sidetrack/`, `AuraCore` became `SidetrackCore`, `AuraKit` became `SidetrackKit`, and the scheme and
targets followed. `git log --follow` and `git blame` see through the move.

## Names that stay Aura

Most of these are stored on phones, in iCloud or at Apple, so changing one loses data or breaks an
install; the last few are looked up by name outside the repo. Do not include them in a search and replace.

| Name | Why it stays |
|---|---|
| Bundle IDs `com.rohunjoseph.aura` and `.AuraWidgets` | They identify the app. A new ID is a different app: no updates, no existing data. |
| iCloud container `iCloud.com.rohunjoseph.aura`, and the key-value store ID | Synced rides, saved places and settings live there. |
| App group `group.app.aura.ios` | The app and its widgets share data through it. |
| The `aura://` link scheme | Invites already sent and widgets on installed builds use it. Another scheme can be added next to it. |
| Widget kinds `app.aura.widgets.lastRide` and `.weeklyGoal` | A changed kind removes the widget from Home Screens. |
| Settings key `auraDidCompleteOnboarding` | Riders would see the first-run screen again. UI tests pass the same key as a launch argument. |
| Map style value `auraTerrain` | Stored on the phone and synced. The Swift case is `terrain`; its raw value stays. |
| Offline map region `aura.pittsburgh` | The downloaded map is found by this ID. |
| Terrain picture ID `aura-terrain-v…` | Cached map pictures are keyed by it. |
| The Supabase project `aura` | It is only a label, and the app reaches the project by its address. |
| Provisioning profile names, and the `AURA_PROFILE_…` settings | They exist in the Apple account and in each Mac's local signing file. |
| `.claude/hooks/aura-task-gate.sh`, `AURA_SKIP_AGENT_GATE`, `AURA_GATE_BUDGET` | Agent hooks outside the repo look for these names. |
| The ignored `Aura/…` paths in `.gitignore` | A pull leaves private files behind in the old folder, the Mapbox token included. |

SwiftData model names (`RideRecord`, `SavedPlaceRecord`, `SeenGemRecord`) never said Aura. They
must not change either: CloudKit derives its record types from them.
