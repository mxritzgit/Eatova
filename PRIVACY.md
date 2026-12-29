# Privacy Policy — Eatova

_Repository data-flow update: 2026-09-14; Coach `/log`, workout logging and
rest alerts: 2026-10-03; text and photo AI moved to Anthropic Claude:
2026-10-08; describing a meal by text or voice: 2026-10-10; food preferences
and the Coach's seven-day context: 2026-10-18; in-app AI consent, Coach
answer reports and export as a file: 2026-10-19; Coach meal-plan and
weekly-check context, recipe target, `/meal` and the remembered daily
counter, health connection per account, Health Connect weight and the scale
import, reminders and app-icon shortcuts: 2026-10-22; Premium subscription
(purchase data, Google Play and the App Store as payment providers):
2026-10-25. Offline AI consent withdrawals updated 2026-12-26._

> **Pending publication (2026-10-08):** the source now sends coach, meal-scan
> and recipe-import requests to Anthropic instead of OpenRouter/Google. The
> published policy at eatova.de still names OpenRouter/Google until it is
> updated; that update belongs before or with the backend rollout.

> **Pending publication (2026-10-19):** the in-app AI consent with its
> separate health-data checkbox, its withdrawal under Settings → AI & data,
> the consent and report logs, the food preferences and the Coach's seven-day
> context described below are not yet in the published policy at eatova.de.
> The same holds for the Coach changes of 2026-10-22 (planned meal titles
> and the weekly check's state in the snapshot, the recipe target line) and
> for the health changes of that day (Apple Health per account, Health
> Connect weight and the scale import).
> App builds released before this change do not ask for the consent; the
> consent is requested and enforced by the app, not yet by our server.

> **Pending publication (2026-10-25):** the Premium subscription and its
> purchase data ("Premium subscription" below) are not yet in the published
> policy at eatova.de. The website text, and the terms for the paid tier,
> must be published before the first purchase is possible; a German draft for
> legal review is in [docs/PREMIUM-LEGAL-DRAFT.md](docs/PREMIUM-LEGAL-DRAFT.md).

> The published German policy for the app and website lives at
> **[eatova.de/datenschutz](https://eatova.de/datenschutz)**. This repository
> document reflects the current app source. The public policy was separately
> corrected on 2026-09-14 at 21:34 UTC after explicit publication approval and a
> live model-configuration check. See the [publication evidence](docs/BACKEND.md#published-privacy-documentation-follow-up).
> Provider contracts, account privacy/retention settings and legal requirements
> remain separate verification needs.

Eatova ("the app") is a nutrition, meal-planning and training app with an AI coach.
This document explains its data flows and the existing privacy-policy terms.
No new store build was installed as part of that backend and website publication.

**Controller:** Moritz Gietl, Zellweg 6a, 92540 Altendorf, Germany ·
support@eatova.de

## What data we process

You enter and the app stores the following, tied to your account:

- **Account / sign-in:** your email address, and either a password or — if you
  choose "Continue with Google" — the identity token Google issues for you (see
  "Google Sign-In" below). We email you an eight-digit one-time code, valid for
  ten minutes, for: confirming your address after sign-up, resetting a
  forgotten password, changing your password while signed in, changing your
  email address (two codes — one to the old, one to the new address, both
  required), and confirming account deletion (see "Delete" under "Your
  rights").
- **Profile / body metrics:** name, email, weight, height, age, biological sex,
  activity level, goal weight, weight goal (lose/hold/gain), dietary preference,
  and your daily targets (calories, macros and steps). When you answer the
  weekly check, the profile also stores the day of that answer. If you
  confirm its proposal, it stores the resulting calibration of your calorie
  estimate as well (an offset in kcal per day). The check is computed on your
  device from your logged meals, weigh-ins and step counts. Water and sleep
  goals are no longer active profile controls.
- **Food preferences (optional):** the foods you avoid, chosen from a fixed
  list (intolerances and allergies such as lactose, gluten, nuts or fish, plus
  pork and alcohol), and a short free text of foods you dislike. Intolerances
  and allergies are health data (Art. 9 GDPR). They are stored with your
  profile and reach the AI coach as described under "Coach chat" and
  "Recipe generator" below.
- **AI consent:** your decisions on the in-app AI consent (see "Why (legal
  basis)"): the version of the consent text, whether you gave or withdrew it,
  whether you gave the separate health-data consent, and the time. Our server
  keeps them as a log that cannot be changed or deleted from the app; the app
  keeps the latest decision in its encrypted local cache.
- **Reports of Coach answers (optional):** when you report a Coach answer or
  a generated recipe picture, we store the message's identifier, the
  conversation's identifier, whether the text or the picture was reported,
  the reason you picked from a fixed list and the time. The message text is
  not copied into the report.
- **Nutrition log:** meals you log (name, calories, macros, portion, barcode/brand
  where applicable, and whether the values came from the AI scan, a meal
  description, a barcode, the product search or your own manual entry), favorites, and your own recipes,
  including preparation, structured ingredients and serving calculations.
  If you add a **photo of your own recipe**, it is re-encoded on your device and
  its entire metadata container discarded first (see "Photos" below), and the
  result is stored **only on your device**, in the app's own directory — it is
  never uploaded to our servers, and a second device shows that recipe with a
  placeholder. Like other app documents, this on-device copy is included in your
  operating system's device backup if you use one (on iOS: the iCloud backup of
  your device). On Android, Eatova is excluded from cloud backups entirely —
  neither a Google Drive backup nor an `adb` backup ever contains app data.
  What Android does still do is carry the pictures over in a **direct
  device-to-device transfer** to your own new phone, so you keep them when you
  switch devices; the app's encrypted local cache and your login session are
  excluded even there. See "Retention" for when it is deleted.
- **Meal planning and shopping:** planned dates, meal slots, recipe snapshots,
  servings, consumption links and weekly shopping-item check states. Scheduling
  a meal alone does not add it to your eaten-food diary.
- **Training:** saved plans/workouts/exercises and completed workout snapshots,
  including actual repetitions, weight or duration where recorded. Workouts
  you log afterwards, by hand or confirmed from a coach `/log` card, are
  stored the same way. A paused
  session checkpoint is kept encrypted on this device. Deleting completed
  history keeps an account-scoped identifier receipt, without the deleted
  workout content, to stop an older offline copy from restoring it. These
  receipts are included in account export and deleted with the account.
- **Weight & progress:** your weight history and your logging streak (the run of
  consecutive days on which you logged a meal), plus lifetime counters (meals
  logged, weigh-ins recorded). Accounts created before August 2026 may still
  carry legacy totals from earlier water/step/workout logging. Those legacy
  counters are distinct from the current completed-workout history. They remain
  part of export and account deletion where present.
- **Coach chat:** the messages you send to the in-app AI coach and its replies.
  You may optionally attach a photo to a coach message (for example a meal or a
  progress picture); it is sent to the AI provider only to generate that reply and
  is not stored afterwards. So the coach can give specific rather than generic
  advice, each coach message is automatically accompanied by a short snapshot of
  your current targets and progress — your body weight, goal weight and the
  weight goal in effect, today's calorie balance (including the calories-burned
  estimate derived from your steps, where a step source is connected) and
  remaining macros, your diet and the foods you avoid or dislike (see "Food
  preferences"), an overview of the last seven days (daily calories and protein
  against your targets, your weight trend and the number of workouts), the
  state of your weekly check (for example still collecting data, fitting, or
  proposing a change, without its figures), the titles of the meals you
  planned for today and tomorrow, per-slot
  nutrition totals and a short list of the meals you logged today (meal slot,
  name and calories, truncated to fit a fixed length limit). Recent messages from the same chat can
  accompany the request. The `/meal` command sends nothing to the coach: it
  opens the meal description (see below) with your text. So the app can show
  today's coach counter after a restart, it keeps the daily limit, the number
  of questions used and the date in its encrypted local cache, without any
  message content; signing out deletes it. Before sending any reply text to the app, the server
  buffers and checks the generated reply. Approved text is then delivered in
  short chunks over the streaming connection, or a safe refusal is returned.
  Only approved assistant replies or refusal messages are stored in chat history.
  Canceling before approval leaves no partial assistant reply; your question
  may remain in the chat. After approval, history may already contain the full
  checked reply even if a dropped connection prevents your device from receiving
  all of it.
- **Coach training briefs:** when you request a plan, you can provide your goal,
  experience, available equipment, frequency, duration and constraints. You may
  explicitly attach the selected plan for discussion or adaptation. This context
  is sent to the AI service for that request; the generated proposal is stored
  with the chat and becomes a saved plan only after adoption.
- **Recipe generator (the `/recipe` command in the coach):** the dish you ask for is sent to
  the AI provider as a normal coach message and is stored in your chat history
  like any other. It carries your diet and the foods you avoid or dislike, so
  the recipe can respect them, and one line naming the meal it is for and the
  calories and protein still open today, which is stored with your message,
  but not the rest of the snapshot. The recipe that comes back (title, description, ingredients,
  preparation, nutrition values) is stored with that chat message so the card
  survives a restart; it becomes one of your own recipes only if you confirm it.
  A picture of the dish is generated for the card by a separate **AI image
  model**; the prompt for it contains only the generated title and description,
  never your original wording. The generated image is stored **only on your
  device** — it is never uploaded to our servers, and a second device shows the
  card with a placeholder. Like other app documents, this on-device copy is
  included in your operating system's device backup if you use one (on iOS:
  the iCloud backup of your device); on Android it is excluded from cloud
  backups entirely and only a direct device-to-device transfer to your own new
  phone carries it across — exactly as described for your own recipe photos
  above. See "Where it is stored and who processes it" and
  "Transfers outside the EU/EEA": this feature involves a transfer to the USA.
- **Workout logging (the `/log` command in the coach):** the workout you
  describe, typed or dictated, is sent to the AI provider like any coach
  message, but without the profile/progress snapshot, a photo or earlier
  messages. It is stored in your chat history like any other message. The
  workout read from it (title, date, duration, exercises with sets,
  repetitions, weights or times, and a note) is stored with that chat message
  (`chat_messages.workout_log`) so the card survives a restart. It becomes
  part of your training history only when you confirm it with Add in the
  review sheet; that entry is then stored like any completed workout.
- **Meal description (optional):** a meal you describe in the food sheet,
  typed or dictated ("Nutella on a slice of toast"), is sent to the AI
  provider to split it into foods and amounts, without the profile/progress
  snapshot, a photo or earlier messages. Our server neither stores nor logs
  the text. The app then looks each food up in your own favorites on the
  device and in the product search (see "Our own product-search index"),
  which receives only the search term. Nothing is logged until you confirm
  the draft with Add; the logged meal is then stored like any other.
- **Apple Health (optional, iOS only):** each Eatova account connects Apple
  Health itself; on a shared iPhone, an account that has not connected neither
  reads nor writes Apple Health data. Once connected and with your
  permission, the app reads your step count and body-weight history from
  Apple Health.
  With the same permission it also writes back to Apple Health: a body-weight
  entry when you record a weigh-in. It reads and writes only these categories
  and accesses no other Apple Health data. The step count is used on the device
  for the day's display, the calories-burned estimate and the weekly check
  (the last three weeks); it is not stored on our servers. If you use the AI
  coach, the calories-burned estimate derived from it (not the step count) is
  part of the snapshot sent with your question. Weigh-ins from other sources,
  such as a scale, are added to your weight history only after you allow the
  scale import in the app; they are then stored and synced like a weigh-in you
  enter yourself (see "Weight & progress"). Which weigh-ins were imported or
  deleted is remembered in the encrypted app cache on the device, so none is
  imported twice.
- **Voice input (optional):** the coach's microphone button (iOS) and the
  meal description's microphone button (iOS and Android) turn speech into
  text. On iOS, audio is captured only while the microphone is active (tap to
  start, tap again to stop) and is converted to text by Apple's speech
  recognition. On Android, the phone's speech recognition app (usually
  Google's) opens, records and converts the audio itself; Eatova does not
  access the microphone and receives only the text. Only the resulting text is
  used — the app neither stores the audio recording nor sends it to our
  servers. The text appears in the field and is sent only when you send it.
  The dictation language you pick (German or English) is remembered on this
  device only.
- **Rest alerts (optional, training):** during a workout the app schedules
  one local notification for the end of each rest or timed interval. The
  operating system delivers it on the device; nothing about it is sent to
  our servers. Its text is generic ("Rest over: Time for your next set.",
  "Time's up: Rest starts now." or "Time's up: Set complete."), without
  exercise names or weights. The app asks for permission during a workout,
  independently of the reminder setting; whether it already explained this
  and asked the system is remembered on this device.
- **Reminders and app-icon shortcuts (optional):** the evening reminder and
  the weigh-in reminder (Monday and Thursday mornings) are local
  notifications that the operating system delivers on the device; they are
  planned on the device from your own entries and nothing about them is sent
  to our servers. Whether each is switched on is remembered per account in
  the encrypted app cache. The shortcuts on the app icon (photo, barcode,
  describe, log weight) only open the app at that place; they carry no
  personal data.
- **Health Connect (optional, Android only):** each Eatova account connects
  Health Connect itself. With permission, the app reads aggregated steps
  during foreground refreshes for the selected day's display and activity
  estimate, and for the weekly check (the last three weeks). With the
  separate weight permission it reads your weight records; weigh-ins from
  them are added to your weight history only after you allow the scale import
  in the app, and are then stored and synced like a weigh-in you enter
  yourself. It writes no health records. Step counts and the daily totals are
  kept in the encrypted app cache and are not persisted to our servers; as
  with Apple Health, the calories-burned estimate derived from them is part of
  the coach snapshot when you use the AI coach. Availability, permission and
  an empty source are handled as distinct states.
- **Premium subscription (optional):** if you buy Premium, you buy it in
  Google Play or the App Store, which handle the payment; Eatova never
  receives your payment details (card, bank account, billing address). Before
  a purchase the server creates a random **account token** for your account
  (not your user id, no personal content); the app passes it to the store
  with the purchase, so the purchase can be assigned to your Eatova account. To grant Premium,
  our server checks the store's proof of purchase and stores, tied to your
  account: the store (Google Play or App Store), the product and plan
  (monthly or yearly), the status (for example active, cancelled but paid
  until the end date, payment problem, expired, refunded), the end or renewal
  date, whether it renews automatically, whether it was a real or a test
  purchase (environment), the store's identifier of the purchase (the Google
  Play purchase token or Apple's original transaction id), the store's latest
  order or transaction id, and technical times of the last check, the last
  store event and (App Store) the latest purchase. For Google Play
  purchases the server asks Google for the current state with the purchase
  token; an Apple purchase is checked on our
  server with Apple's signature alone, without contacting Apple. When the
  stores' optional notifications are switched on, Google and Apple tell our
  server about renewals, cancellations and refunds, and the server updates
  the purchase record; it also keeps each notification's id, without your
  account, for up to 90 days, so a repeated delivery can be recognised. The app keeps the last state of your plan and today's
  usage counts in its encrypted local cache, and remembers whether the
  Premium screen after the onboarding and the notice about changed limits
  were already shown and on which day it last offered Premium at a daily
  limit; signing out deletes them.

In addition, and **not** tied to your account:

- **Crash diagnostics:** builds configured with a Sentry DSN enable the
  crash-reporting SDK; a missing/empty DSN leaves it inactive. This is a build
  setting, not an in-app consent toggle. On an error an enabled build sends a
  technical report — the error type,
  an allow-listed technical detail such as a database status code, the Dart stack
  trace, and standard device/app context (device model, OS version, app version,
  build environment). Before anything leaves the device it passes a filter that
  works as an allow-list: unknown error objects are reduced to their type name
  alone. Your name, email address, body metrics, meals, weight history and coach
  messages are not part of a crash report. See "Sentry" below.
- **Technical request data:** our server endpoints (Supabase Edge Functions) and
  our product-search index receive the IP address your device connects from, as
  every internet service does. We store it only for abuse and cost protection —
  see "Retention". The rate-limit records written by our endpoints do not hold
  the address in clear text: they keep a **SHA-256 hash** of it together with a
  request counter.

We do **not** collect advertising identifiers, location data, contacts or
payment details, and the app contains **no advertising SDK and no
product-analytics or tracking SDK**. Purchases use the platforms' own billing
(Google Play Billing, Apple's StoreKit), not a third-party subscription
service.
The only third-party telemetry component in the app is the crash reporter named
above; it reports errors, not usage. Its automatic session tracking — which
would report every app start and every return to the foreground — is switched
off in the app's configuration.

**Photos:** every photo the app sends out — whether taken in-app or picked from
your gallery, for meal analysis or for the coach — is re-encoded on your device
first and its entire metadata container is discarded. GPS coordinates, capture
time and camera/device identifiers written by the system camera are removed on
the device, before the photo is uploaded.

## Where it is stored and who processes it

- **Supabase** (Postgres + Auth, EU region) hosts your account and all the data
  above, except what is marked as device-only there (recipe pictures, the step
  count). Every row is protected by row-level security so it is only accessible
  to your authenticated account. On your device the app additionally keeps an
  offline copy of supported account data, including diary, weight, profile,
  recipes, plans, shopping checks and workout history. It is encrypted with a
  key held in the operating system's keystore; pending writes use an
  account-scoped durable outbox.
- **Anthropic** (the Claude API) generates the AI text and reads photos, solely
  to produce the response. The current source uses **Claude Sonnet 5.5** for:
  - coach-chat messages — together with the profile/progress snapshot and any
    photo you attach, as described above — and the safety/topic classifier;
  - a recipe you ask the coach for, drafted from your wording plus your diet
    and the foods you avoid or dislike, the meal it is for and today's open
    calories and protein (no other profile data, no photo);
  - training requests, with the explicit brief and any selected-plan context;
  - a workout you describe with `/log`, read from your wording alone (no
    profile snapshot, no photo);
  - meal photo analysis, with the optional food note you add;
  - a meal you describe in words, read from your wording alone (no profile
    snapshot, no photo);
  - recipe import, which reads the text of a recipe you paste or share.
- **OpenRouter** (routing to **Google**'s image model
  `google/gemini-3.1-flash-image`) generates only the picture for a coach
  recipe card. Its prompt contains only the generated recipe title and
  description, never your wording, profile or photos.

  Server settings can override these defaults. The exact configuration names
  and dated rollout evidence are in [Backend](docs/BACKEND.md#ai-configuration).
  The classifier receives the message text, not the profile snapshot, chat
  history or attached image. Ordinary chat can include up to ten recent messages.

  All of these run through our server (Supabase Edge Functions). We rely on the
  providers' commercial API terms to keep your API traffic out of model
  training; our server does not send a per-request opt-out parameter, so this
  rests on account configuration and provider policy rather than on something
  our code enforces.
- **Google Sign-In** (optional). If you sign in with Google, Google processes
  your Google account identifier, email address, name and the device/connection
  data involved in the sign-in in order to issue the identity token we exchange
  for an Eatova session. Email/password sign-in does not use Google's
  authentication service; the optional AI features are separate.
- **Our own product-search index** (Meilisearch, `eatova.de/meili`, on a server
  we operate in Germany) answers product and barcode searches from a copy of the
  public Open Food Facts database. It receives the search term or barcode (for a
  meal description: the food names read from it) and the IP address of your
  device; **no account identifier and no profile data are
  sent.** If the index is unavailable or switched off, the same query goes
  straight to Open Food Facts instead.
- **OpenFoodFacts** is queried for public product/nutrition data when you
  search or scan a barcode, and whenever our own index is not used. Your identity
  is not sent with these queries. **Product photos** in search results,
  favorites and recent meals load directly from the Open Food Facts image
  servers (`images.openfoodfacts.org`, `static.openfoodfacts.org`), which see
  your device's IP address and the photo requested, never your account. Meals
  and favorites logged from such a product keep the photo's address in their
  synced entries, so the photo shows on your other devices too.
- **Sentry** (`ingest.de.sentry.io`, EU region — reports are sent to and stored
  in the EU) receives the crash diagnostics described above. The SDK is
  configured to send no personal data by default (`sendDefaultPii = false`), to
  attach neither screenshots nor the on-screen view hierarchy, to run neither
  session replay nor performance tracing, and to keep the SDK's automatic
  session tracking off (`enableAutoSessionTracking = false`), so no app starts,
  foreground changes or other usage signals are sent; only errors are reported.
  Every report and every diagnostic breadcrumb additionally passes the
  allow-list filter described above before it is sent.
- **Apple Speech Recognition** converts your spoken coach questions and meal
  descriptions to text if you use voice input on iOS. The app requests on-device recognition, so on devices where Apple
  provides an offline model for your language the audio never leaves your phone.
  Where no on-device model is available, Apple processes the audio on its servers
  instead; see Apple's privacy policy. In either case only the resulting transcript
  reaches our systems, never the audio.
- **Your Android speech recognition app** (usually Google's) records and
  converts your spoken meal description if you use voice input on Android,
  under that provider's terms; it may process the audio on its servers. Only
  the resulting text reaches Eatova, never the audio.
- **Google Play and the Apple App Store** (only if you buy Premium) sell the
  subscription and process the payment, the renewal and any refund under
  their own terms and privacy policies, as independent controllers; they are
  not our processors, and we receive from them only the purchase data listed
  under "Premium subscription". Our server queries Google's Play Developer API
  with the purchase token, and Apple and Google can send notifications about
  your subscription to our server. Cancelling, refunds and payment questions
  go through the store. The purchase records are stored in our Supabase
  database like your other data, and no third-party subscription service is
  involved. The one possible addition: if the optional Google notifications
  are switched on, Google delivers them through Google Cloud Pub/Sub in our
  own Google Cloud project, which then processes the message (the app's
  package name, the purchase token, the product or order id and the event
  type, not your name or payment details) for us; this processor role is to
  be confirmed before the notifications are switched on.

Management, service-role and AI provider credentials remain server-side.
The app contains public Supabase client configuration and a limited product
search fallback. Runtime search credentials can be either a search-only key or
an expiring, index-scoped tenant token, depending on server configuration. They
provide access to public product data and can be rotated independently of a build.

## Transfers outside the EU/EEA

The published service policy places the main hosted data in the EU: Supabase runs in an EU region, the
crash reports go to Sentry's EU ingest endpoint, and our product-search index
runs on a server in Germany.

The configured AI path involves recipients in, or routing to, the United States:

- **Anthropic, PBC** (San Francisco, USA) — the provider of the Claude models
  for Coach/classification, recipes, training drafts, workout logs, meal
  analysis and recipe import,
- **OpenRouter, Inc.** (San Francisco, USA) and **Google** (USA) — only for the
  generated recipe pictures (router and image model). This entry is about the
  image model only; Google Sign-In is a separate service provided to users in
  the EU by Google's European entity.

These AI transfers happen when you use coach chat, a coach recipe/training
proposal, a coach workout log, AI meal analysis, a meal description or
recipe import, and only after you gave the in-app AI consent (see "Why
(legal basis)"). The published policy
identifies the **Standard Contractual Clauses** adopted by the EU
Commission (Art. 46(2)(c) GDPR). Despite these safeguards, a residual risk
remains that US authorities can access data held by US providers, and that your
rights may be harder to enforce there than in the EU. If you do not want this,
do not give the AI consent, or withdraw it; every other feature of the app
works without the coach, the AI meal scan, meal description and recipe
import.

Apple's speech recognition may also process audio on Apple's servers where no
on-device model is available for your language, and your Android speech
recognition app may process it on its provider's servers (see above).

## Why (legal basis)

We process this data to provide the tracking features you ask for — i.e. to perform
the service you signed up for (GDPR Art. 6(1)(b)), and, for optional Apple Health
read/write, Health Connect steps and weight, the scale import, voice input and AI features, on the basis of the permission you
grant in-app (Art. 6(1)(a), Art. 9 for health data).

**In-app AI consent.** Before the first AI use — the photo scan, describing a
meal, a Coach message (including `/recipe`, `/plan` and `/log`) or recipe
import — the app shows a consent sheet. It names the features, what they
send (photos, text, dictated text, meals and nutrition values, profile goals,
diet and avoided foods, weight and weight trend, and for the Coach the
seven-day overview), the providers (Anthropic; OpenRouter with Google's image
model for recipe pictures) and that processing can happen in the USA. You
consent by tapping "Agree and continue" (Art. 6(1)(a)) and by ticking a
separate, unticked checkbox for your health data
(Art. 9(2)(a)); without the tick you cannot continue, and "Not now" cancels
the action without sending anything. The decision is logged on our server
(see "AI consent" above) before the first request goes out; if the server
cannot be reached, nothing is sent. The consent is per account and per
version of the text: when what is sent or to whom changes, the app asks
again.

You can withdraw the consent at any time under Settings → AI & data. The
withdrawal takes effect on this device immediately. AI features ask again
before sending anything. If the server is unreachable, the app retries
when you return to the app or reconnect with the same account.
It does not affect the lawfulness of
processing before the withdrawal.

**Premium subscription.** Checking your purchase, assigning it to your
account, granting the higher limits and showing the status in the app are
needed to perform the subscription contract (Art. 6(1)(b)). The same holds
for the store notifications about renewals, cancellations and refunds. No
consent is asked for this; it only happens if you buy Premium.

Reports of Coach answers rest on our legitimate interest in finding wrong,
harmful or inappropriate AI output and in meeting app-store rules for AI
features (Art. 6(1)(f)); filing one is up to you.

Crash diagnostics and the short-lived storage of the hashed IP address for rate
limiting rest on our legitimate interest in a stable app and in protecting our
servers from abuse and runaway cost (Art. 6(1)(f)).

## Your rights

You can, at any time:

- **Access / export** your data. The in-app export (Today → Settings →
  Export data) requests a JSON copy of your stored data directly
  from our servers — every table that belongs to your account: profile, food
  diary, favorites, recipes, weight log, lifetime statistics, training plans,
  meal plans, shopping checks, training history/deletion receipts, coach chats,
  daily coach quota counters, AI usage counters, your AI consent log and your
  reports of Coach answers. The app can copy the full returned export or share
  it as a file through your device's share sheet; the file is written to the
  app's temporary folder for the share and deleted afterwards. Device-only pictures and unsynced changes
  are not part of this server export. Every section is read page by page
  until the server has no more rows; outside the diary a section stops at a
  safety bound of 100,000 rows. Missing
  or truncated sections are explicitly identified. The Premium purchase
  record and the account token are not in the in-app export, because the
  store's purchase identifiers stay on our server; the Profile shows your
  plan, its status and the end or renewal date, and you can request the full
  record by email. You can also request your data by email.
- **Correct** supported editable values in the app, or contact us for other
  corrections; completed training history is intentionally immutable.
- **Delete** your account and all associated data — in-app via Today →
  Settings → Delete account, which removes your auth record; every app
  table hangs off it with `on delete cascade` and is deleted with it. You
  confirm the deletion with an eight-digit one-time code emailed to you, on top
  of typing the confirmation word — deletion is immediate and irreversible
  once confirmed, there is no grace period. Deletion also removes the
  Premium purchase record and the account token, but it does **not** cancel
  a subscription in Google Play or the App Store: cancel it there, otherwise
  the store keeps billing. With an automatically renewing subscription the
  app warns about this before the deletion.
- **Withdraw your AI consent** under Settings → AI & data (see "Why (legal
  basis)"), and **withdraw health/voice permission** in the platform privacy
  settings or Health Connect permissions. Account/data deletion is available
  as described above.

To exercise a right or ask a question, contact **support@eatova.de** (also
reachable from Settings → Feedback & support, which prefills only the app
version and build in the subject). You also
have the right to lodge a complaint with your data-protection authority.

## Retention

Data is kept until you delete it or delete your account. Coach-chat history is kept
so you can revisit conversations; you can delete individual chat sessions in-app.

Exceptions:

- the **rate-limit records** that hold the hashed IP address are deleted after
  two days. The deletion is performed by the server endpoints themselves as part
  of a later request, not by a scheduler, so a record can outlive the two days by
  the length of a quiet period.
- **crash reports** are kept only as long as needed to diagnose and fix the
  error. The period is set and enforced by the crash-reporting service, not by
  this app.
- the **pictures of recipes** — both the picture generated for a coach recipe
  and a photo you took of one of your own recipes — live only in the app's own
  directory on your device. A single picture is deleted when you delete the
  recipe it belongs to; all of them are deleted when you sign out, when a
  different account signs in on this device, and when you delete your account.
  Because they never reach our servers, this deletion on the device is the only
  one they need. A copy that your operating system's device backup has already
  taken is governed by that backup, not by the app.
- a technical **request-deduplication marker** (a request ID, no content) is
  written when certain counters are updated, so a retried request cannot be
  counted twice. Markers older than 30 days are removed on the next new counter
  update for the same account, or when the account is deleted. A duplicate retry
  does not trigger this cleanup; inactive accounts can retain older markers.
- the **daily coach counters** — one number per day recording how many coach
  messages you used, so the daily limit can be enforced. They hold no message
  content. Counters older than 90 days are deleted; the current day's counter is
  never deleted, because it is the one the limit is being counted against. As
  with the rate-limit records above, the deletion is performed by the server
  endpoints themselves as part of a later request rather than by a scheduler, so
  a counter can outlive the 90 days by the length of a quiet period. Until they
  are deleted, these counters are part of the data export you can request.
- **daily AI-provider usage** records contain your account identifier, UTC day
  and the number of reserved provider calls, without prompts, images or answers.
  They enforce an independent limit that is not refunded after a failed call.
  Records older than 30 days are removed on the first permitted provider call
  of a later UTC day; inactivity or disabled AI processing can delay cleanup.
  Account deletion removes that account's records. Your own records are included
  in the data export. Separate global counters contain only daily totals and no
  account identifier; the same request-triggered cleanup applies to them.
- the **AI consent log** and your **reports of Coach answers** are kept as
  long as your account exists, as evidence of your decisions and for the
  review of reported output, and are deleted with the account. The app does
  not offer to delete single entries; both are part of the data export. The
  app clears its cached consent decision when you sign out or switch
  accounts. An unsent withdrawal stays encrypted on the device for that
  account so the app can send it when you sign back in. The pending copy
  is removed once the server records the decision or when you delete the
  account on this device. Older versions used one slot for both decisions.
  If that slot is temporarily unreadable during sign-out, it stays encrypted
  until the app can check it again or the account is deleted on this device.
- the **Premium purchase record** and the **account token** are kept as long
  as your account exists, also after the subscription ended, so a renewal,
  refund or restore can be assigned and the Profile can show "expired on";
  they are deleted with the account. The **store notification ids** hold no
  account identifier; they are removed once older than 90 days, when the
  next notification arrives (not by a scheduler). Invoices and payment
  records are kept by Google or Apple under their terms, not by Eatova.

Recipe version history preserves previous versions and deleted recipes so you
can inspect and restore them. Deleting the current recipe removes it from the
active collection; its history remains until account deletion. Recipe history
is included in the in-app data export. Recipe pictures remain on the device.

Sync operation receipts retain request fingerprints, identifiers and original
results to prevent duplicate changes after an uncertain connection. Depending
on the operation, a result can include recipe content, a planned meal or
counters. These records and deletion markers have no automatic expiry and are
removed with the account. Operational replay metadata is available through an
authorized data-access request; the in-app export contains the user-data sections
described above and reports sections it could not fully retrieve.

Other data has no automatic expiry and is kept until you delete it or delete
your account.

Training-history deletion receipts retain only the account/history identifiers
needed to reject stale replays; they remain until account deletion. Local
checkpoints/outbox data are isolated to the account and cleared with account
cleanup. Provider-side retention is governed by the applicable service terms,
not by deleting a local copy alone.

## Children

Eatova is not directed at children under 16 and should not be used by them.
The app enforces this age limit technically: a profile age below 16 cannot be
entered in the app, and the database rejects such values as well (minimum age
16, in line with Art. 8 GDPR for consent involving health data under Art. 9).

## Changes

The date at the top identifies this repository update. Changes to the published
policy and any required in-app notice have a separate publication process; the
verified website publication is recorded in [Backend](docs/BACKEND.md#published-privacy-documentation-follow-up).
