# Apple TV UX audit implementation

Source: https://artifacts.microapps.space/a/cebvthv930b3 (revision 3, read 22 November 2026).

The full audit remains the scope. A passing build alone does not establish completion. Existing native-player work predates this implementation and must be preserved.

## Findings

| ID | Requirement | Evidence / status |
|---|---|---|
| T1 | No Top Shelf extension | Extension implemented and embedded; shared keychain, cached artwork and typed actions. Physical Home Screen verification pending. |
| T2 | Home hero is logo‑only: no metadata, no Play / More Info | Hero metadata, synopsis, resume/progress, info, favorite and paging implemented. Focus/remote regression covered. |
| T3 | Item page blocks on a full‑screen spinner | Snapshot header and Start Over verified with enrichment delayed 8 seconds; delayed skeleton and retry below header. |
| T4 | Search is a regular tab in 4th position | Native search-role tab implemented. |
| T5 | Libraries hidden behind one “Media” tab | Superseded 2026-11-27: the sidebar was replaced by the top tab bar (Search, Home, Movies, Series, Library, Settings). The Library tab shows large library cards in the app-owned order; library navigation is exercised by UI tests. |
| T6 | Movies / TV Shows tabs are flat grids | Curated Movies/Shows hero, recent, unplayed, genre and Browse All sections implemented. |
| T7 | Profile switch = sign‑out inside Settings | Saved-profile overlay implemented; switching without sign-out passed UI test. |
| T8 | Continue Watching and Next Up duplicated | Single landscape Up Next row; natural autoplay and socket-disabled reconciliation passed. |
| T9 | Inconsistent thumbnail shapes | Landscape playable rows; portrait browsing; circular cast implemented. |
| T10 | Row headers are focus stops | Non-focusable headings and trailing See All tiles implemented, including the custom episode row; one-Down focus test passed. |
| T11 | Home rows get new UUID ids on rebuild | Deterministic group IDs and retained row models implemented. |
| T12 | “Start Over” only via long‑press | Visible Start Over plus progress inside Resume; snapshot UI test passed. |
| T13 | Overview can’t be expanded | MORE opens the full overview sheet. |
| T14 | Detail row order and duplicate rows | Episodes, Cast, Similar, Extras, Info order; duplicate seasons removed; inline season selection implemented. |
| T15 | Sort / layout / shuffle unreachable on tvOS | Labelled Sort/Filter/Layout/Shuffle bar implemented; all controls receive focus in UI test. |
| T16 | Icon‑only filter rail on the side edge | Horizontal labelled filter controls implemented. |
| T17 | Full‑screen spinners on Home, Library, Search | Shared delayed StateContainer and retained search results implemented. |
| T18 | Deep links: item only, pushed onto whatever tab is selected | Typed item/play/library links route through Home; parser tests and real system-URL cold item/warm play/library integration passed. |
| T19 | Post‑play “Next Episode” is a text action; PiP off | Artwork/countdown overlay and PiP lifecycle implemented; countdown state and native playback path passed. Physical PiP verification pending. |
| T20 | Player error alert can’t be dismissed with Menu | Dismissible native-player error binding implemented. |
| T21 | No tab customization or persistence; icon TODOs | Persisted tab selection and app-owned library ordering/visibility implemented; see SDK availability correction below. |
| T22 | Linear 0.2 s state animations | Primary screen transitions use smooth animation with Reduce Motion support. |
| T23 | Poster context menu has no Play / Remove from Up Next | Context actions implemented with playback, Start Over, removal, series, watched and favorite actions. |
| T24 | TV Shows / Movies tab ids are random per launch | Deterministic core and library tab IDs implemented. |
| T25 | No mapping to Apple TV user profiles | Current-TV-user entitlements and isolated preference pointer implemented; physical profile verification pending. |
| A1 | After playback, Home relies solely on the WebSocket | Immediate progress merge plus ordered report/refetch implemented; socket-disabled playback UI test passed. |
| A2 | Background refresh truncates a scrolled library to page 1 | Loaded-window reconciliation and retained row models implemented; 250-item window state tests passed. 250-item integration passed: scrolled past item 200, completed a scene-foreground refresh, retained loaded extent, scroll and focus. |
| A3 | Poster action errors are silently swallowed | App-level itemActionErrors subscriber and shared action-error toast implemented. |
| A4 | Resume / Next Up refetch during playback (likely) | Home progress-row invalidation deferred while playback is active. |
| A5 | Three observation systems mixed | Application source fully migrated to Observation; zero ObservableObject, @Published or legacy @Stateful declarations. Handle-replacement observation tests passed. |
| A6 | View models built eagerly in View.init | LazyState used for screen-owned models and coordinators. |
| A7 | JSON re‑serialized on the main actor | JSON presence parsing moved to ItemPatchDecoder actor; typed field merges replace main-actor serialization. Five merge regressions passed; generated schema checked against pinned SDK. |
| A8 | Home waits for its slowest row; failed rows vanish | Rows published before requests complete; stable models retained across rebuilds; row error/retry UI implemented. |
| A9 | Five error mechanisms, 67 bare ProgressViews | StateContainer for navigation lifecycle, delayed placeholders, action failures through shared toast. Startup and primary navigation use delayed skeletons; operation-specific progress controls remain for actual in-place work. |
| A10 | tvOS push = stacked fullScreenCovers | Real NavigationStack pushes and visible-destination modal host implemented; native playback presentation verified. |
| A11 | iOS code still ships in a tvOS-only product | iOS app/targets/scheme/packages/guards/admin models removed; tvOS CI/docs updated. Unused editor/image-provider models and 260 unused localization keys removed; all 58 catalogs validated. |
| A12 | Image memory cache TTL 300 s, no prefetcher | Memory TTL removed; cost limit retained; cancellable next-card prefetch implemented. |
| A13 | Deep‑link race and mis‑routing | Root captures launch URLs and waits for startup plus session restoration; newer links cancel older work, with version and cancellation checks before presentation. Cold/warm system-URL integration, including cold Play, passed. |

## Required delivery gates

- tvOS-only project, packages, source, CI and documentation; tag `last-universal`, branch `tvos-only`.
- StateRegressionTests and focus-trace UI tests included in `make test`.
- NativePlaybackTests and PlaybackRegressionTests remain green.
- First-frame snapshot detail; zero full-screen navigation spinners; placeholders delayed 250 ms.
- LAN first Home row within 400 ms; progress reconciles within 300 ms without a socket.
- Preserve loaded library extent, scroll and focus through refresh and playback.
- Profile switch from Settings; libraries are one click away in the Library tab.
- Device verification: Top Shelf Up Next and Play links within 2 seconds; Apple TV profile mapping; TestFlight installation and playback (upload succeeded; installation/playback remain pending).
- Instruments verification on slowest supported hardware and Apple TV 4K (3rd generation), LAN and 80 ms RTT: zero page-load or scroll hitches over 33 ms in a 1,000-item library.

## Current evidence

- `last-universal` tags original HEAD `0cce318`; development branch is `tvos-only`.
- Existing native-player changes were preserved. The implementation remains uncommitted for review.
- tvOS app and embedded Top Shelf extension compile in the simulator.
- `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-audit-merge-tests2.log`: five typed merge and seven state tests passed.
- `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-audit-observation-tests7.log`: ten state tests (including Observation and countdown) and socket-disabled playback UX passed, 11 total with no failures.
- `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-audit-complete-tests4.log`: all 40 tests passed after the Observation migration, including all four native playback tests.
- `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-audit-paging-tests5.log`: real 250-item library integration passed (35 seconds): scrolled beyond item 200, backgrounded/reactivated, awaited completed refresh, retained loaded count and exact focused poster. This test is in `make test-paging` and both CI workflows.
- `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-audit-release-paging.log`: final 250-item integration passed in 38.7 seconds. Together with the 41 core regressions, all 42 automated checks passed after the final changes.
- The paging test exposed scene notifications missing from foreground invalidation. Application and scene notifications are now merged; the test passed after the fix.
- `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-audit-final-retention-tests.log`: 18 focused checks passed after retained-model reconciliation, including all five App UX checks, episode continuity, paging and eleven state checks. Fresh row descriptors keep updated metadata while retaining loaded models; tab replacements also accept fresh titles without replacing navigation stacks.
- `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-audit-release-archive.log`: final unsigned device archive succeeded at `.build/SwiftfinX-tvOS.xcarchive` (arm64, minimum tvOS 26.1). Both app and extension contain the same team-prefixed shared keychain group and App Group; the extension is embedded with the TV Top Shelf extension point.
- The final core run exposed subtitle-test synchronization and accessibility query issues. Tests now use immediate requested transport state, a stable detail Play identifier and native menu cells (avoiding underlying detail language text). The isolated seek/track-change regression passed in `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-audit-caption-state-tests5.log`; the complete final suite passed all 41 checks with zero failures in `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-audit-release-tests.log` (473.6 seconds).
- An overlay containment crash found by integration tests was corrected by parenting the hosting controller to AVKit; the previously crashing path passed afterward.
- App source scan returns no `ObservableObject`, `@Published`, legacy `@Stateful`, `objectWillChange`, or `os(iOS)`/`os(tvOS)` guards.
- Generated DTO merge schema matches JellyfinAPI 3.4.0. CI and TestFlight workflows run the regression suite and schema check before packaging.
- SDK correction: Xcode 27.2 marks `tabViewSidebarHeader` tvOS 27+ and `TabViewCustomization` unavailable on tvOS. Native header is used on 27+, with a profile-button fallback on 26.1 and persisted app-owned library customization.
- Device discovery on 22 November 2026 found only simulated Apple TVs. Physical Home Screen, Apple TV profile switching, PiP, TestFlight installation and performance gates remain unverified.
- `Scripts/prepare-paging-fixtures.py` creates an isolated 250–5,000-item development library using hard links, with internet metadata and artwork extraction disabled. The default is 1,000 items for performance runs.

## Additional acceptance audit

- Rechecked device availability after the final suite: both listed Apple TVs remain simulated. Physical gates remain unverified. Xcode automatic provisioning subsequently succeeded for distribution export using its configured account; no physical Apple TV was available for development profiles.
- A new system-URL integration test exposed cold routing during session restoration. URLs are now captured by the persistent root and queued until the store and session are ready. An older asynchronous route is cancelled when a newer link arrives; cancellation is checked again after resetting the Home stack.
- `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-acceptance-deep-links3.log`: cold item, warm Play and warm library links passed through Home, starting from a selected library tab. The test is included in `AppUXTests` and therefore `make test` and CI. `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-acceptance-ux.log`: all six affected UX regressions passed after the fix, including cold item/Play and warm item/Play/library links, saved profiles and socket-disabled progress reconciliation. The refreshed unsigned archive succeeded in `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-acceptance-archive.log`, replacing `.build/SwiftfinX-tvOS.xcarchive` with the routing fix. The core command now includes 42 tests (the prior 41 plus this routing regression), with paging checked separately.

- Distribution export originally dropped required capabilities from completely unsigned archives. `Scripts/archive-signing.py prepare` now preserves the resolved entitlements in temporary app and extension signatures before automatic export. `verify` checks signatures through Security (including DER), App Group, shared keychain, TV-user mode, profile grants, team, expiry and distribution debugging restrictions. The local TestFlight flow and Fastlane both enforce verification before upload.
- `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-acceptance-export-entitlements.log`: distribution export succeeded. `.build/acceptance-export-entitlements/Swiftfin X.ipa` passed the complete package verifier; the earlier package without shared capabilities was rejected. The updated Fastlane runner compiled in `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-acceptance-fastlane.log`.
- The first TestFlight upload reached App Store Connect validation and was rejected because the Top Shelf extension omitted `UIRequiredDeviceCapabilities = arm64`. The source plist now declares arm64; the extension was rebuilt by Xcode (`/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-acceptance-extension.log`) and replaced in the archive, with matching app/extension versions and groups verified. The package verifier now also enforces arm64 and matching build numbers.
- `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-acceptance-export-final.log`: corrected distribution export succeeded. `.build/acceptance-export-final/Swiftfin X.ipa` passed signature, metadata and profile verification. `/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-acceptance-upload-final.log`: Xcode reported `100%: Upload succeeded` and `EXPORT SUCCEEDED`; the retry was accepted by App Store Connect. Processing completion, TestFlight installation and physical playback remain unverified.

## Outstanding acceptance blocker

The final device recheck (`/Users/snowbear/projects/swiftfin-recovery/tmp/swiftfin-final-acceptance-devices.json`, 22 November 2026) again found only simulated Apple TVs. This hardware blocker persisted across three consecutive goal turns. The goal remains incomplete and is blocked on physical-device access, rather than treated as fully verified.

Required physical evidence still missing: TestFlight installation/playback after processing; Home Screen Top Shelf display and Play within 2 seconds; Apple TV profile isolation; PiP lifecycle; first Home row within 400 ms and socket-independent progress within 300 ms; and the 1,000-item Instruments run on the slowest supported Apple TV and Apple TV 4K (3rd generation), on LAN and at 80 ms RTT, with no hitches over 33 ms. Upload acceptance does not prove App Store Connect processing completion or device behavior.

## Signing and large-library verification

`make test` runs the core 42 regressions; `make test-paging` exercises the separate large-library fixture.

The embedded extension requires its own distribution profile with the shared App Group, keychain and current-user entitlements. CI accepts `BUILD_TOP_SHELF_PROVISION_PROFILE_BASE64` and `TOP_SHELF_PROFILE_NAME_BASE64`, alongside the existing main-app signing inputs. Local `Scripts/testflight.sh` uses Xcode automatic export signing for both targets. The corrected verified archive was uploaded successfully using the configured Xcode account. App Store Connect processing and physical TestFlight installation/playback remain unverified.

For repeatable large-library tests, run `true setup`, then `python3 Scripts/prepare-paging-fixtures.py --count 1000`. This creates a separate **Paging Fixtures** library from generated development media. Physical timing and focus-retention results must be recorded here after an actual device run.

## Performance tracing

Use Instruments Points of Interest with subsystem `com.microapps.swiftfinx`, category `UX`. `NavigationSelected`, `DetailSnapshotVisible` and `PosterRowVisible` mark navigation milestones; `PlaybackStopped` and `PlaybackProgressPublished` mark immediate progress reconciliation. Paired `ContentGroups`, `LibraryPage` and `LibraryWindowRefresh` intervals measure loading and reconciliation. Events contain no server addresses, credentials or title metadata. Measure first-row latency, progress latency and animation hitches on the required physical devices and network conditions before declaring the timing gates passed.

## Original finding details

### T1 — No Top Shelf extension

Required behavior: Add a Top Shelf extension (sectioned/inset style) that reads server URL + token from an App Group keychain and serves Up Next with displayAction/playAction deep links.

Original evidence: project.pbxproj has no TVTopShelfContentProvider target; only static “Top Shelf Image (Wide)” assets

### T2 — Home hero is logo‑only: no metadata, no Play / More Info

Required behavior: Hero = logo, a “S2 · E4 · 31 min left” line, a one‑line synopsis, [Resume] [More Info] [+], and page dots. Auto‑advance only when the hero isn’t focused.

Original evidence: Swiftfin tvOS/Components/CinematicSelectionContentGroup.swift:84‑105 (episodes show series logo only, 54‑60)

### T3 — Item page blocks on a full‑screen spinner

Required behavior: Snapshot‑first: build the header from the passed BaseItemDto, show skeleton rows, and run requests with async let.

Original evidence: Shared/Views/ItemView/ItemView.swift:134‑136 · ItemContentGroupProvider.swift:77‑95 (4 sequential awaits)

### T4 — Search is a regular tab in 4th position

Required behavior: Tab(value: .search, role: .search).

Original evidence: Shared/Coordinators/Tabs/TabItem.swift:128‑139 (no role: .search)

### T5 — Libraries hidden behind one “Media” tab

Required behavior: TabSection("Library") built from user views, with customizationID per library.

Original evidence: Shared/Coordinators/Tabs/MainTabView.swift:41‑59

### T6 — Movies / TV Shows tabs are flat grids

Required behavior: Reuse ContentGroupView with an ItemTypeContentGroupProvider: hero + rows + “Browse All”.

Original evidence: TabItem.swift:83‑103

### T7 — Profile switch = sign‑out inside Settings

Required behavior: Avatar in .tabViewSidebarHeader → profile overlay (saved users on this server, Add, Switch Server, Sign Out…).

Original evidence: Shared/Views/SettingsView/SettingsView.swift:94‑117

### T8 — Continue Watching and Next Up duplicated

Required behavior: One “Up Next” row (resume + next episodes) in landscape with progress.

Original evidence: CinematicSelectionContentGroup.swift:56 (includesNextEpisodes: true) + DefaultContentGroupProvider.swift:71

### T9 — Inconsistent thumbnail shapes

Required behavior: Rule: playable‑now (Up Next) = landscape + progress; browsable titles = portrait.

Original evidence: PosterGroup.swift:41 (Next Up portrait) · DefaultContentGroupProvider.swift:121 (Latest forced landscape)

### T10 — Row headers are focus stops

Required behavior: Non‑focusable headers; trailing “See All” tile at the end of each row.

Original evidence: Shared/Components/PosterHStackLibrarySection.swift:62‑116

### T11 — Home rows get new UUID ids on rebuild

Required behavior: Deterministic ids: "home.resume", "home.latest.<libraryID>".

Original evidence: Shared/Objects/ContentGroup/PosterGroup.swift:37, 55 (id: UUID().uuidString)

### T12 — “Start Over” only via long‑press

Required behavior: Visible secondary button when progress > 0; progress bar inside Resume.

Original evidence: Shared/Components/PlayButton.swift:77‑83

### T13 — Overview can’t be expanded

Required behavior: Focusable “MORE” → glass sheet with the full text.

Original evidence: ItemView+Description.swift:46‑50 (lineLimit(3), not focusable)

### T14 — Detail row order and duplicate rows

Required behavior: Episodes → Cast (circular) → More Like This → Extras → Info grid (genres, studio, audio, subtitles).

Original evidence: ItemContentGroupProvider.swift:136‑190 (genres/studios first), 211‑218 (Seasons row + selector), 232‑258 (one‑tile Season row)

### T15 — Sort / layout / shuffle unreachable on tvOS

Required behavior: Top pill bar with labels: Sort, Filter, Layout, Shuffle.

Original evidence: PagingLibraryView.swift:171‑190 (menuContent iOS‑only), 263‑290 (toolbar Shuffle in a hidden nav bar)

### T16 — Icon‑only filter rail on the side edge

Required behavior: Horizontal labelled pill bar (pattern already exists in SearchView.swift:55‑72).

Original evidence: Swiftfin tvOS/Extensions/View/Modifiers/FilterBarModifier.swift:36‑76

### T17 — Full‑screen spinners on Home, Library, Search

Required behavior: Skeletons that keep layout; keep previous results while searching; delayed placeholder (250 ms).

Original evidence: ContentGroupView.swift:113‑119 · PagingLibraryView.swift:197‑200 · SearchView.swift:110

### T18 — Deep links: item only, pushed onto whatever tab is selected

Required behavior: Typed DeepLink { item, play, library }, routed to Home’s stack.

Original evidence: Shared/Services/DeepLink.swift:27‑33 · TabCoordinator.swift:50‑54

### T19 — Post‑play “Next Episode” is a text action; PiP off

Required behavior: Custom up‑next overlay with thumbnail + 10 s countdown; enable PiP.

Original evidence: Swiftfin tvOS/Views/VideoPlayer/NativeVideoPlayer.swift:628‑654, 163

### T20 — Player error alert can’t be dismissed with Menu

Required behavior: Real binding; dismiss → pop the player.

Original evidence: NativeVideoPlayer.swift:68‑70 (isPresented: .constant)

### T21 — No tab customization or persistence; icon TODOs

Required behavior: tabViewCustomization + scene storage.

Original evidence: MainTabView.swift:15 · TabItem.swift:12

### T22 — Linear 0.2 s state animations

Required behavior: .smooth / .snappy springs; respect Reduce Motion.

Original evidence: ContentGroupView.swift:151‑152

### T23 — Poster context menu has no Play / Remove from Up Next

Required behavior: Play / Resume, Start Over, Remove from Up Next, Go to Series, Mark Played, Add to Favorites, in that order.

Original evidence: Shared/Extensions/JellyfinAPI/BaseItemDto/BaseItemDto+Poster.swift:236‑267 · PosterButton.swift:102 (tvOS long-press path)

### T24 — TV Shows / Movies tab ids are random per launch

Required behavior: Deterministic ids ("tab.movies", "tab.library.<id>").

Original evidence: Shared/Coordinators/Tabs/TabItem.swift:89 (id: "library-\\(UUID().uuidString)")

### T25 — No mapping to Apple TV user profiles

Required behavior: Runs-as-current-user: remember the Jellyfin user per Apple TV profile and skip the picker.

Original evidence: No entitlements file in the tvOS target; no com.apple.developer.user-management

### A1 — After playback, Home relies solely on the WebSocket

Required behavior: On stop: optimistic merge into ItemStore + refetch user data / next up. On reconnect or foreground: mark progress rows stale.

Original evidence: MediaProgressReporter.swift:50‑68 (stop reports only) · ServerSocketManager.swift:202‑204 · ContentGroupView.swift:168

### A2 — Background refresh truncates a scrolled library to page 1

Required behavior: Reconcile: refetch up to the loaded count and diff into the IdentifiedArray.

Original evidence: PagingLibraryViewModel.swift:279‑332 (offset reset, elements = page 1)

### A3 — Poster action errors are silently swallowed

Required behavior: One app‑level toast that subscribes to itemActionErrors.

Original evidence: UserSession.swift:40 itemActionErrors; senders BaseItemDto+Poster.swift:276,287 · SessionInfoDto+Poster.swift:148; no subscriber (verified)

### A4 — Resume / Next Up refetch during playback (likely)

Required behavior: Throttle; pause home invalidation while the player is active.

Original evidence: ResumeItemsLibrary.swift:30 · NextUpLibrary.swift:29

### A5 — Three observation systems mixed

Required behavior: Finish the @Observable migration; ViewModel stops being ObservableObject.

Original evidence: 25 @Observable vs 25 ObservableObject · 61 @Published · 87 import Combine · SharedElement.swift:44‑66 bridges via objectWillChange

### A6 — View models built eagerly in View.init

Required behavior: Create in .task or a lazy @State wrapper.

Original evidence: ItemView.swift:50 · ContentGroupView.swift:43 · PagingLibraryView.swift:87 (State(initialValue:))

### A7 — JSON re‑serialized on the main actor

Required behavior: Decode/merge in a background actor; hand finished records to MainActor.

Original evidence: UserSession+Items.swift:62‑64 · ItemRecord.swift:96‑150 (~4 encode/decode per item)

### A8 — Home waits for its slowest row; failed rows vanish

Required behavior: Stream rows in; per‑row error with retry.

Original evidence: ContentGroupViewModel.swift:140‑148 · PosterGroup.swift:32

### A9 — Five error mechanisms, 67 bare ProgressViews

Required behavior: One StateContainer + one toast channel.

Original evidence: ErrorView ×28 · .errorMessage alerts ×47 · toasts ×17 · ContentUnavailableView ×5 vs ~23 ad‑hoc texts

### A10 — tvOS push = stacked fullScreenCovers

Required behavior: Real NavigationStack on tvOS, or cap the modal depth.

Original evidence: NavigationCoordinator.swift:27‑45 · NavigationInjectionView.swift:62‑82

### A11 — iOS code still ships in a tvOS-only product

Required behavior: Delete it (Phase 0). There is no upstream remote configured, so the cost is giving up blind upstream merges; cherry-pick translations and JellyfinAPI fixes instead.

Original evidence: Targets “Swiftfin iOS” + “Swiftfin iOS Screenshots” · Swiftfin/ 121 files / 14.5k lines · Shared: 12 iOS-only files (1.2k lines), ~2k lines in os(iOS) branches across 80 files, 159 os(tvOS) guards · Admin dashboard + item editor view models 26 files / 2.7k lines · iOS-only packages LNPopupUI, Mantis, GoogleCast

### A12 — Image memory cache TTL 300 s, no prefetcher

Required behavior: Drop the TTL (rely on cost limit); ImagePrefetcher for next N cards.

Original evidence: SwiftfinApp+configure.swift:40‑41

### A13 — Deep‑link race and mis‑routing

Required behavior: Consume on appear + change; typed routes.

Original evidence: MainTabView.swift:136 (onChange only) · DeepLink.swift:28‑33

