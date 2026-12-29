# Training — Nachtstudio

> **Superseded on the tab root by the dark redesign (2026-09-28).** The app is
> dark-only now, so the Training-only forced theme (`TrainingStudioTheme`,
> `TrainingStudioChrome`) is gone and the tab follows the app theme. The root
> shows the design's header, "This week" strip, next-workout card, Quick
> start, Weekly volume and Recent, fed by the store's training derivations
> (`models/training_insights.dart`). Workouts are chosen through Quick start
> instead of A–G tabs, and plan edit/delete sit behind the card's round
> adjust button. The plan library (with its studio artwork) and the plan
> editor below are unchanged; the player and history changed on 2026-10-03
> (see [Workout player](#workout-player-list-2026-10-03); logged workouts:
> [spec](superpowers/specs/2026-10-03-training-flow-and-coach-log-design.md)
> §6). Report:
> `.agents/dark-redesign-2026-09-28/worktree/.superpowers/sdd/plan/task-5-report.md`.

> **Light mode (2026-10-04).** The app follows the display mode again. On a
> light backdrop `TrainingStudioArtwork` re-tones the dark studio photo as a
> duotone from the hero-glow lavender (`arcStart`) to the backdrop
> (`studioDuotone`), so it no longer fades into a grey fog. The asset itself
> is unchanged; on a dark backdrop the photo shows as shot. Capture:
> `test/design/training_player_capture_test.dart` (`training-plans-00`) at
> `7a05b818`; the suite left the test pass on 2026-10-21.

Concept 09, selected on 2026-09-13, is implemented as a native Flutter Training
page. The dark studio photography, expressive headings, lavender start action
and open exercise rows give Training its own character within Eatova.

## Puls workout player, 2026-12-29

The owner selected the Puls prototype. Its violet ground, DM Sans type
and mint controls are scoped to the workout route and its sheets in
[PulsScope](../lib/src/screens/training/player/puls.dart). It follows the
same visual direction in either app theme. Real device status and navigation
bars stay under platform control. The dial tracks a repetition of the
animation. Set progress and actual time have their own labeled readouts.

The current set has editable steppers, numerical inputs and one large
confirmation action. A bodyweight move shows rest beside the goal with
optional load below. A timed goal can change until the first set of this
exercise is underway. The history schema has one duration per exercise.
Changing it later would rewrite earlier sets. Timer choices apply to
that workout only and are reflected in the finished session's frozen
copy. The source plan remains unchanged.

The [session checkpoint](../lib/src/models/training_session.dart) keeps
future rest choices, personalized timer goals and explicit pause offsets
locally. Completed history rejects local control fields. The active clock
excludes explicit workout holds, while completed set timestamps and actual
session start and finish are wall-clock times. Adjusting rest to zero also
replaces the impending timer message and cancels its follow-up alert.
An invalid weight prevents a timed start, auto-advance and automatic
logging until corrected. The exercise menu includes a read-only sequence
with demonstration links so browsing cannot silently skip a set.

The [research and asset comparison](WORKOUT-RESEARCH.md) informed this
revision. It supersedes the visual arrangement in the October section below.
The [session controller](../lib/src/services/training_session_controller.dart)
remains the only authority for timers and completed sets.

The overview introduces the workout with a still. The
[player](../lib/src/screens/training/training_player_screen.dart) places the
current exercise first, then the remaining exercises, then previous exercises
in reverse order. References and stored indices stay in plan order. A known
exercise plays on entry, including while its first timed set is waiting to
start. The next exercise takes this position during the preceding rest.
Undo is available in the active menu across that transition and on the
last completed row. An unmatched exercise keeps its own name and notes.

The [inline preview](../lib/src/screens/training/player/player_motion.dart)
and the detail sheet share playback code. Only visible, active previews
animate. Scrolling offscreen, expanding rest, opening a sheet or leaving
the app drops the inline atlas. The preview remembers the playback phase
and manual pause. A failed view can be retried. Reduced motion starts on
the poster and still allows explicit play.

The [interval clock](../lib/src/screens/training/player/player_interval.dart)
has a dedicated start action for single timed sets. Short landscape screens
and compact screens with enlarged text put the countdown directly under
the movement so a long exercise title cannot separate them. Starting the
clock brings it back into view. Pausing an animation cannot log a set,
pause an interval or change the deadline. The [integration test](../test/training/player_motion_integration_test.dart)
checks this separation with real rendered assets and the app fonts.

## Templates and exercise demonstrations, 2026-12-28

The empty Training tab offers five editable plans and a separate exercise
library. With an active plan, both remain under Quick start. The
[templates](../lib/src/training/training_template_catalog.dart) produce
local drafts for the existing review editor. Only Save writes a plan and
selects it. A retry in the same editor uses the same manual ID. Starting a
workout is a separate action. The [exercise sources and progression notes](TRAINING_EXERCISES.md)
explain the 14 sessions, 20 bodyweight moves and 10 dumbbell moves.

Open the demonstration from the exercise library, curated or Coach plan
preview, workout overview, player card or expanded rest view. A saved name
must match a whole English or German catalog name or a specific alias.
Unmatched exercises keep their own text. The original plan, exercise IDs,
history, synchronization protocol and Coach payload stay unchanged.

The sheet shows the movement, written steps and one form cue. The user
can pause, scrub, switch between two camera angles and play at half speed.
Reduce Motion shows a representative frame until the user presses Play.
The demonstration has its own playback clock. Covering the player keeps
existing deadlines intact, while time spent watching a demo cannot start an
unseen work interval. After dismissal the player reconciles the elapsed time.

### Atlas animation and playback

The [Atlas rendering guide](ATLAS-MOTION.md) supersedes the first clothed
athlete implementation. All 30 demonstrations and both viewpoints use
the anatomical model with a white surface, charcoal shorts, and localized
red and coral accents. The colors illustrate training emphasis. The
[localized legend](../lib/src/training/exercise_muscles.dart) uses the same
mapping as the renderer. The [mapping test](../test/training/exercise_muscles_test.dart)
compares both catalogs.

The [rig](../lib/src/training/exercise_rig.dart) checks dimensions before
decoding, shares the small poster grid and releases offscreen atlases.
The [painter](../lib/src/training/exercise_painter.dart) selects a tile
using the current playback phase. The inline and expanded views pass
playback choices and one still between them. The animation clock runs
independently of the workout clock.

## Design and behavior

- Training uses the existing dark Eatova tokens in either app appearance. The
  shell, bottom navigation and native system bars match the studio; leaving
  Training restores the app appearance. Other tabs retain their design.
- The artwork is bundled and works offline. It is decorative equipment
  photography, not a generated picture of the user's exercise. Numbered exercise
  tiles work for arbitrary custom plans without guessing their movements.
- A–G select the actual workouts in a plan. The first three prescribed exercises
  form a compact preview. All exercises can be expanded, and each row reveals
  its rest interval and notes. No data is discarded or inferred.
- Start remains at the foot of a normal phone. Short windows and large text
  scroll the action with the content. Existing sessions expose Resume instead
  of a second Start. Feedback reserves its own space so retry stays tappable.
  Hidden Training tabs and covered routes yield their toast host.
- The plan library shows the active plan first with studio artwork, goal and
  lettered workout overview. Search matches plan names, goals and workouts.
  Descriptions expand without selecting a plan. Empty/no-result states keep
  manual creation and Coach accessible.
- Opening the editor or Coach from the library does not save or adopt a plan.
  Selection captures its account-bound callback and rejects a plan removed
  while the sheet was open. Removing an implicit active plan resets selection
  to the replacement plan's first workout.
- Existing editing, confirmed deletion, history, player recovery, explicit Coach
  adoption, account isolation and persistence continue through their existing
  callbacks. No backend, schema or dependency changes are required.

## Workout player (list, 2026-10-03)

Decision D1 (owner, 2026-10-03): the player is a list of exercise cards in
the existing dark studio look (spec
`docs/superpowers/specs/2026-10-03-training-flow-and-coach-log-design.md`
§5). Code: `screens/training/training_player_screen.dart`, its widgets in
`screens/training/player/`, the ledger in
`services/training_session_controller.dart`.

- **One tap per set.** ✓ completes a repetition set; a timed set has ▶ (3 s
  get-ready), counts down, completes at zero and offers "Done early". After ▶
  the same button turns into ✓ but stays disabled during the 3 s get-ready
  (as does Done early), so a double tap never logs a set that did not run. The
  ledger stays a sequential prefix: only the active set's ✓ is enabled, the
  others show a visibly disabled ✓ (supersets are out of scope). Tapping the
  most recent completed ✓ undoes it (its rest and alert end, its values
  become the row draft). The active card's menu: Skip set, Complete N
  remaining as planned, Skip exercise. Pause/Resume and Discard sit in the
  header menu.
- **Prefill (A2).** Reps are planned reps. Weight for set *k*: a weight
  changed earlier in this exercise carries forward, else Last time set *k*
  (or its last set), else empty; Last-time sessions without any weight are
  ignored (`lastWeightedTrainingPerformanceFor`; the log editor's planned
  sets use the same rule). Last time is computed once per route; its cell
  copies into the active row on tap. Prefilled values are muted until the
  set's ✓.
- **Layout (A3).** Header: title, sets done/total, active time, Finish, menu.
  Done exercises collapse to "3/3 sets · 10/8/8 · 80–90 kg" (the one just
  finished stays open through its rest); upcoming ones show the plan. The
  active row is dominant (✓ 56 dp) and scrolls into view on activation and
  resume. ✓ and a drag on the list close the keyboard; fields use Done. The
  rest bar is pinned at the bottom (mm:ss 36 pt, −15 s, +15 s, Skip) and
  expands to a full-screen rest view; ✓ on the next set ends a rest early.
  +15 s is off while it would pass the planned rest (the cap of A4). The bar
  never takes the active row's space: it is capped at 40 % of the screen
  height, and while the body leaves no room for its controls (the keyboard
  shrinks it as the next weight is typed) the bar waits and comes back when the
  keyboard closes; the rest itself keeps running.
- **Time keeps running (A4).** A running rest or timed set is a UTC deadline
  (`phase_ends_at`, local-only). Background, lock, covering pages and dialogs
  never pause; only the menu's Pause, Save & leave and Finish do (a failed
  completion stays paused until Retry resolves). On resume
  `catchUp` completes a timed set at its deadline and runs its rest from
  there; a rest that ended unseen leaves the next timed set waiting for ▶.
  After process death a running rest continues and a timed set whose
  deadline passed waits at zero for ✓. Rest follows every completed set
  except the workout's final one, also between exercises (with the completed
  exercise's rest). Completion times are clamped to the start; `startedAt` is
  the first ✓ or ▶; a save more than 5 minutes after the last set finishes
  at that set.
- **Alerts (A5).** One local notification per running phase under
  `restAlertIdForSession`, scheduled at phase start for its deadline with
  generic texts (no exercise, no weight). After a running timed set that a
  rest follows, a second reserved id
  (`restAlertFollowUpIdForSession`) plans the follow-up "Rest over" alert at
  ▶ for interval end plus rest: the app applies that rest only once it sees
  the interval end, so a lock during the interval still alerts. Nothing is
  scheduled while notifications are off (iOS rejects the request); turning
  them on in the system settings plans the running phase on the next resume.
  Opening the player first cancels whatever an earlier process planned under
  either id; ✓/Skip/Undo/Pause/Finish/Discard/leaving and closing the route
  cancel both. A rest or interval that ends in the foreground vibrates once.
  On Android a phase end seen in the foreground also posts an immediate cue
  (`RestAlertCue`, id `restAlertCueIdForSession`) on the training channel:
  its sound, no heads-up, removed after 5 s. The scheduled Android alert is
  inexact and may arrive late, and the player cancels it at the deadline
  anyway; iOS delivers on time and posts no cue. The first workout shows one
  explainer before the system prompt (`RestAlertPermissionGate`, once per
  device: after "Not now" only the chip remains). With alerts off the rest bar
  shows a quiet "Alerts off" chip: if the system was never asked (also after
  "Not now"; iOS lists no notification switch before a request) it asks for
  permission, otherwise it opens the notification settings. The home page pins
  scheduling to the account that opened the player
  (`GuardedRestAlertScheduler`). Tapping an alert, also the one that launched
  the app, opens Training and, for the account that owns the saved workout,
  resumes it once the tabs show. Today's workout row reads "In progress ·
  Resume" while a checkpoint exists and resumes it the same way.
- **Keep awake (A6).** Owner `training-player` holds the display only while a
  timed set, or the rest leading into one, runs with the player on top
  (owners never release each other's hold).
- **Finishing (A7).** Finish opens a "Finish workout" sheet (it also opens
  itself after the last set): a summary ("2 of 6 sets completed · 1 set
  skipped · 3 open"), an optional note and an honest primary. With every set
  done or skipped the primary is "Save workout"; with open sets it reads
  "Save N sets, skip the remaining ones" and "I did the remaining sets — log
  as shown" sits below it, then "Keep training". Missing repetitions on a
  completed set disable both saves until entered. With no completed set the
  sheet says "No set is completed yet, so there is nothing to save." and
  offers only "Discard workout" and "Keep training". A refused checkpoint
  (`onPersist` → false, the plan changed) shows "not stored" and Finish still
  saves the frozen plan copy. Leaving then never promises a saved place: back
  asks "Leave without saving?" with Finish (when a set is done), Leave
  without saving (no write) and Stay; a Save & leave that is refused keeps
  the player open and asks the same. When a failed completion is still
  pending, Retry stays visible and the dialog's Finish retries that
  completion, so a refused place never leaves the player without an exit.
- **Writes.** Actions checkpoint at once; field and note edits are debounced
  (600 ms) and flushed on any lifecycle change, cover, terminal intent and
  dispose. Terminal intents still win over older checkpoints; failures stay
  sanitized and retryable.
- **Accessibility.** Set done, rest start and rest over are announced with
  `SemanticsService.sendAnnouncement`; ✓/▶ carry "Complete set 2" style
  labels; 320 px and 2.0 text reflow (the rest bar scrolls within 40 % of
  the height).

### Superseded rules (spec §4)

| Old rule (source) | New rule |
|---|---|
| Background/covered routes pause; nothing resumes (TRAINING-DESIGN-2026-09-08.md "Workout player", handoff) | Rest and timed intervals run on wall-clock deadlines; only an explicit pause or process death stops them |
| Pause/resume is the dominant control; Next/Previous visible | ✓ per set is dominant; pause, skip and undo live on the row / exercise menu |
| No notifications | One rest/interval alert per phase plus a follow-up "Rest over" after a timed interval, generic text |
| Recovery always paused | Recovery continues a still-running rest; a timed interval whose deadline passed during process death waits at zero for ✓ |
| No rest after an exercise's last set | Rest after every completed set except the workout's final set |
| Rep sets need Start | ✓ completes a rep set directly |

The tests that encoded the old rules were rewritten and renamed:
`training_session_controller_test.dart`, `training_player_screen_test.dart`,
`training_automatic_flow_test.dart`, `training_qa/player_lifecycle_test.dart`,
`training_qa/timer_recovery_test.dart`; the lock scenario is
`training_qa/rest_survives_background_test.dart`.

## Rendered preview

| Training | Plan library |
| --- | --- |
| ![Training](training-preview/training.png) | ![Plans](training-preview/library.png) |

| Exercise notes | Resume |
| --- | --- |
| ![Exercise notes](training-preview/exercise-details.png) | ![Resume](training-preview/resume.png) |

These are real Flutter renders with bundled fonts and illustrative plan data.

## Verification

- Flutter 3.47.2 / Dart 3.13.2, matching CI; strict analysis passes.
- Full Flutter suite: 4,390 passing tests, 95.25% line coverage (26,121/27,423;
  generated localization excluded, required floor 88%). The final typography,
  image fade and accessibility refinements pass 94 focused tests. PR CI runs
  the full suite again against the final commit.
- The screen-reader regression fails without the semantic tap action and passes
  with it, including actual workout selection. Recovery/retry, stale plan
  selection, implicit plan replacement, reduced motion, toast routing and
  native bar restoration have behavior coverage.
- Thirteen real-font Flutter renders cover German/English, normal and 200% text,
  narrow portrait and landscape, keyboard, loading, error, empty and resume.
  Word geometry is checked with the actual bundled fonts.
- Android debug APK builds from the final source with dummy Supabase defines.
- Direct source/diff review covers state retention, modal results, accessible
  actions and toast routing. No backend, schema or dependency rollout is needed.

Detailed logs, the image prompt and the remaining responsive/state renders are
kept in the ignored `.agents/training-nightstudio/` evidence directory. The
topic branch is `design/training-nightstudio`, based on main `ab7d9f3` (Recipe
Spotlight PR #84). Delivery follows the protected-main PR workflow after green
CI. The PR records the final push/merge; a physical-device installation is a
separate delivery step.
