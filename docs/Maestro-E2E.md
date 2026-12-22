# Maestro E2E suite

Clicks through the app before every TestFlight build and App Store release, against the same demo Readeck server Apple's reviewers use (`https://readeck.mnk.any64.de`).

## Running it

```
scripts/e2e.sh                          # every flow, before a release
scripts/e2e.sh --smoke                  # the short set
scripts/e2e.sh --shards 3               # every flow, spread over three simulators
scripts/e2e.sh maestro/11_search.yaml   # just this one
```

It builds the app, logs into the demo server, runs the flows in `maestro/`, and deletes every bookmark they created again, even if a flow fails.
`--app <path>` skips the build and installs an app you already have.
Extra simulators are named after the first one with `-2`, `-3` and so on, and stay around for the next run.

Requirements: Xcode command line tools, the [Maestro](https://github.com/mobile-dev-inc/maestro) CLI, a JDK (`brew install openjdk` if `java -version` fails), and the `asc` CLI configured with the `readeck` profile for credentials.

Override the demo credentials instead of going through `asc`:

```
READECK_E2E_USER=... READECK_E2E_PASSWORD=... scripts/e2e.sh
```

## How login works

The demo server only supports OAuth, and Maestro can't reliably drive the system web sheet `ASWebAuthenticationSession` opens.
`scripts/e2e.sh` runs the OAuth authorization code flow itself with `curl` (register a client, submit the login form, approve the consent screen, exchange the code), the same steps a human would go through, then launches the app with the resulting token as a Debug-only launch argument.
`E2ETestSupport` (in the app, compiled out of Release builds) picks it up before the first render and writes straight to the keychain, so every flow starts already logged in.
The OAuth login screen itself stays a manual device check, same as the Local Network prompt.
The access token never expires on its own (Readeck doesn't send `expires_in`), so `scripts/e2e.sh` revokes it via `/api/oauth/revoke` when it exits, even on failure.
Logging out in the app revokes the token on the server, so the logout flow gets a second session of its own.
The dynamically-registered OAuth client isn't revoked separately: Readeck only keeps client registrations in a 10-minute cache, not persisted storage, so they expire on their own.

## Test data

Flows create their own bookmarks with `scripts/seed_bookmark.js` (in `maestro/`), which sends a known article along, so the server fetches nothing and every flow knows what text to expect.
Every bookmark the suite creates, through that script or through the add-bookmark screen, is tagged with a label unique to that run (`e2e-<timestamp>-<pid>`), never the literal `e2e`.
This demo server is shared with other sessions and the App Store review team, so a fixed label would let two runs step on each other's cleanup.
The suite only ever touches bookmarks under its own label and deletes all of them when it exits.

## What is covered

✅ covered by a flow, 🟡 covered up to the point named, ✋ manual.

| Area | Feature | | Flow, or why not |
|---|---|---|---|
| Login | Launch with a session, list loads | ✅ | `01` |
| | Unreachable server, error, second try | ✅ | `60` |
| | OAuth web sheet | ✋ | System web sheet, the suite gets its token through the API instead |
| | Local Network prompt | ✋ | System prompt, needs a server in the local network |
| | Logout, stays logged out after a restart | ✅ | `61` |
| Lists | All, Unread, Favorites, Archive, pull to refresh | ✅ | `10` |
| | Search with and without a match | ✅ | `11` |
| | Add a label, open its list | ✅ | `12` |
| | Pagination | ✅ | `17` |
| | Card layouts | ✅ | `31` |
| Actions | Add a bookmark | ✅ | `02` |
| | Archive, other bookmarks stay | ✅ | `03` |
| | Restore from the archive | ✅ | `14` |
| | Favorite, delete, undo delete | ✅ | `13` |
| | After archiving: next article, list, stay | ✅ | `15` |
| | After archiving from a label list | ⚠️ | `16`, fails because of a known app bug, see below |
| | Swipe action configuration | ✅ | `32` |
| Reader | Modern reader, progress, floating buttons, jump to last position | ✅ | `22` |
| | Legacy reader, hidden progress bar, after a restart | ✅ | `21` |
| | Font, size, margins, progress style, hidden elements, after a restart | ✅ | `20` |
| | Color theme | 🟡 | `20` picks one, whether the colors are right only shows in its screenshot |
| | Custom colors, custom CSS | ✋ | System color picker, and the result needs eyes |
| | German labels | ✅ | `06_reader_settings_german` |
| | Summary card | 🟡 | `06_summary_on_device_hint`, the simulator has no language model, so the text itself is manual |
| | Original page and links open in the app | ✅ | `25` |
| | How it looks and scrolls | ✋ | Needs eyes and a device |
| Highlights | Add, list, remove | ✅ | `23` |
| | Undo | ✋ | Shake gesture |
| Sharing | Share options | ✅ | `05` |
| | Original link, Readeck link, PDF | 🟡 | `24`, up to the system share sheet |
| | Send by email | 🟡 | `06_email_without_server_mail`, the draft is system UI |
| | `readeck://` link | ✅ | `26` |
| | Share extension | 🟡 | `27` opens it with a link, `26` covers its link back into the app. Saving is manual, Maestro can't see the extension well enough to make sure the bookmark gets the run's label |
| Listening | Voices, queue, play, pause, speed, next, close | ✅ | `40` |
| | Changing the speed keeps the article | ⚠️ | `41`, fails because of a known app bug, see below |
| | Sound, lock screen, background playback | ✋ | Needs ears and a device |
| Offline | Open a cached article | ✅ | `04` |
| | Lists and reader menu while offline, back online | ✅ | `50` |
| | Real loss of network | ✋ | The flows use the debug switch, flight mode needs a device |
| Settings | Appearance, sorting, reading settings, after a restart | ✅ | `30` |
| | Offline reading and images, after a restart | ✅ | `35` |
| | Image cache | ✅ | `33` |
| | Debug menu | ✋ | Not part of the App Store build |
| | Legal and support screens | ✅ | `34` |

### Known app bugs

Flows tagged `known-bug` describe the right behavior and fail until the app is fixed.
They are not part of a normal run, start them by name and change the tag to `full` with the fix.

- `16_archive_in_label_list`: archiving an article opened from a label list sometimes opens an article from outside that list or freezes the app.
- `41_speed_keeps_article`: changing the speed while an article plays skips to the next one and drops the current one from the queue.

The mini player ignores some taps, about one in three in a test with twelve.
`40_listen_to_article` repeats the tap for that reason, drop that once it is fixed.

## Notes for the next change

- Flows don't depend on each other. Each one seeds the bookmarks it needs and starts with `runFlow: subflows/launch_signed_in.yaml`, which wipes the app, so settings changed by another flow are gone.
- Tag every flow `full`, and `smoke` as well if it belongs to the short set. Untagged flows never run.
- The app runs in English in the flows, whatever language the simulator uses. System dialogs still follow the simulator, match both languages there.
- `launch_signed_in.yaml` launches with the injected session and dismisses the "What's New" sheet a fresh install always shows (`VersionManager`) and any leftover "Allow Paste" dialog.
- Maestro waits for a still screen between two commands. Anything with a short countdown needs both taps in one command, see `13_favorite_delete_undo`.
- Files under `maestro/subflows/` are building blocks, not flows: `maestro test maestro/` only runs the top-level files.
- Tapping a `Toggle` dead-center lands on its label text, not the switch. `subflows/flip_toggle.yaml` hits the switch, but it needs an accessibility identifier, matching the label text only finds the label.
- Switch tabs with `subflows/go_to_tab.yaml`. Lists shrink the iOS 26 tab bar while scrolling, and the other tabs are gone from the screen until it is expanded again.
- `inputText` writes to the simulator's pasteboard via CoreSimulatorBridge. The next screen that reads the clipboard (e.g. the add-bookmark screen's clipboard check) can trigger iOS's "Allow Paste" system dialog, which once shown persists across app relaunches for the rest of the simulator's boot session. `subflows/dismiss_paste_dialog.yaml` taps it away, matching the German and English button text, so the suite doesn't depend on the simulator's language.
