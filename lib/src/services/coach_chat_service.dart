import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show compute, visibleForTesting;
// Only for the `ClientException` arm below: a connection that dies MID-STREAM
// is past everything functions_client wraps, so the type arrives raw.
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/l10n.dart';
import '../models/chat_message.dart';
import '../models/chat_session.dart';
import '../models/coach_recipe_proposal.dart';
import '../models/coach_training_proposal.dart';
import '../models/coach_training_context.dart';
import '../models/coach_workout_log.dart';
import '../models/plan_limit_hit.dart';
import '../models/plan_status.dart' show PlanFeature, freePoolResetOf;
import '../models/user_profile.dart';
import 'coach_quota_reset.dart';
import 'crash_reporter.dart';
import 'local_day.dart';
import 'sync_error_messages.dart';
import 'user_rpc.dart';

/// Wire form of the /recipe `preferences` field: only what is set, codes for
/// diet and avoided foods, the normalized dislikes text. coach-chat validates
/// the same shape (`parseRecipePreferences` in recipe.ts).
Map<String, Object> recipePreferencesPayload(FoodPreferences preferences) => {
  if (preferences.diet != DietPreference.none) 'diet': preferences.diet.name,
  if (preferences.avoidances.isNotEmpty)
    'avoid': foodAvoidancesToWire(preferences.avoidances),
  if (normalizeFoodDislikes(preferences.dislikes) case final dislikes
      when dislikes.isNotEmpty)
    'dislikes': dislikes,
};

/// Coach-chat backend bridge.
///
/// Rate limit (per plan tier), safety filter and the model call all live in the
/// `coach-chat` edge function. This class only loads history from
/// public.chat_messages (RLS scopes it to the user), invokes the function,
/// reads the counter via get_chat_quota_today, and manages sessions by RPC.
class CoachChatService {
  /// [chatFrist], [rezeptFrist], [planFrist], [logFrist] and [fristPuffer]
  /// are test seams alone and default to the constants below. The real
  /// deadlines are minutes long, so no test can sit one out; the timing cases
  /// run the same ledger at a fraction of its scale, with their numbers still
  /// DERIVED from
  /// [chatDeadline] / [recipeDeadline] so a changed constant changes the case.
  CoachChatService(
    this._client,
    this._userId, {
    Duration? chatFrist,
    Duration? rezeptFrist,
    Duration? planFrist,
    Duration? logFrist,
    Duration? fristPuffer,
  })  : _chatFrist = chatFrist ?? chatDeadline,
        _rezeptFrist = rezeptFrist ?? recipeDeadline,
        _planFrist = planFrist ?? planDeadline,
        _logFrist = logFrist ?? workoutLogDeadline,
        _fristPuffer = fristPuffer ?? _deadlineGrace;

  final SupabaseClient _client;
  final String _userId;
  final Duration _chatFrist;
  final Duration _rezeptFrist;
  final Duration _planFrist;
  final Duration _logFrist;
  final Duration _fristPuffer;

  // -------------------------------------------------------------------------
  // Deadlines
  // -------------------------------------------------------------------------
  /// Deadline for a plain coach question.
  ///
  /// Calibrated against what the SERVER can really spend, not against its
  /// provider caps alone. `coach-chat` has no request budget of its own —
  /// unlike analyze-meal, whose `ANALYZE_MEAL_REQUEST_BUDGET_MS` (55 s) is
  /// exactly what `HttpTimeoutPolicy.mealAnalysis` is derived from. Only the
  /// two provider round trips are capped (`PROVIDER_TIMEOUTS_MS` in handler.ts:
  /// 15 s classify + 45 s answer); the ten Supabase hops around them —
  /// /auth/v1/user, both request gates, the auth-fail gate, loadHistory,
  /// claim_chat_quota, the two stores, maybeAutoTitle, touchSession — carry a
  /// per-call deadline at best and no sum at all, so they come on top. The
  /// ledger:
  ///
  ///     15 s  connect plus body upload (an image may ride along; the same
  ///           allowance `mealAnalysis` budgets for its upload)
  ///   + 15 s  those ten round trips (one client-side PostgREST timeout)
  ///   + 60 s  the two provider caps
  ///   +  5 s  the small JSON answer coming back
  ///   = 95 s
  ///
  /// The old 75 s claimed "15 s of headroom over the server" but covered the
  /// two caps only, so 14 s of upload plus a provider using its full budget cut
  /// the connection while the server was still writing an answer it had already
  /// charged a daily slot for. Move this together with `PROVIDER_TIMEOUTS_MS` —
  /// and keep [_nachzuegler] either way: while the server has no total budget,
  /// no client-side number can be the right one.
  ///
  /// Without any deadline at all a network switch left the future hanging until
  /// the OS tore the connection down, and the composer stayed dead meanwhile.
  static const Duration chatDeadline = Duration(seconds: 95);

  /// Deadline for /recipe: the same ledger as [chatDeadline] with three provider
  /// round trips (15 s classification + 45 s draft + 60 s image = 120 s) and a
  /// base64 image travelling back, which gets 15 s instead of 5 s —
  /// 15 + 15 + 120 + 15 = 165 s. The image budget went 30 -> 60 s on
  /// 2026-09-02 (`PROVIDER_TIMEOUTS_MS.image`: OpenRouter needs 10-40 s and
  /// ships a 2-3 MB PNG); the old 135 s would have cut a card the server was
  /// still finishing. The earlier 120 s left 30 s for everything that is not
  /// a provider call, which the upload and the DB hops eat by themselves.
  static const Duration recipeDeadline = Duration(seconds: 165);

  /// Classification and draft generation without the recipe's 60-second image
  /// request. Keep response headroom for the larger structured plan payload.
  static const Duration planDeadline = Duration(seconds: 105);

  /// Deadline for /log: the same two provider calls as a plan (15 s classify
  /// plus the 45 s answer budget for the extraction) and a small JSON answer,
  /// so the plan ledger covers it.
  static const Duration workoutLogDeadline = planDeadline;

  /// Grace the outer `timeout` gets on top of the abort signal. The signal is
  /// the clean exit (it tears the socket down); the timeout is the guarantee,
  /// for HTTP clients that ignore `abortTrigger`.
  static const Duration _deadlineGrace = Duration(seconds: 5);

  /// The daily limit as the SERVER named it, learned from the last function
  /// answer or quota 429.
  ///
  /// The only reliable source there is: `get_chat_quota_today` merely echoes
  /// the limit it is handed, so the client cannot ask for it. null until the
  /// server has spoken once.
  int? _serverTageslimit;

  int? get serverDailyLimit => _serverTageslimit;

  /// Test seam for the state the app reaches after the first server answer.
  @visibleForTesting
  set serverDailyLimit(int? value) => _serverTageslimit = value;

  void _tageslimitMerken(int? limit, {DateTime? startedAt}) {
    // The next quota RPC uses this limit. A late reply must not replace
    // the current plan's limit just before that read.
    if (startedAt != null &&
        coachQuotaDay(startedAt) != coachQuotaDay(clock.now())) {
      return;
    }
    if (limit != null && limit > 0) _serverTageslimit = limit;
  }

  /// The account's plan changed tier or limits (`SubscriptionController
  /// .tierChanges`, docs/PREMIUM.md 4.5): the remembered limit and the
  /// account's quota slot follow the plan at once, so a cold start neither
  /// relocks an upgrade with the old limit nor counts a downgrade against the
  /// old one.
  void adoptPlanLimit(int dailyLimit, {required int used}) {
    if (dailyLimit <= 0) return;
    _serverTageslimit = dailyLimit;
    // The plan supersedes whatever the slot held.
    _gedaechtnisGelesen = true;
    final spent = used.clamp(0, dailyLimit);
    rememberQuota(
      ChatQuotaSnapshot(
        used: spent,
        remaining: dailyLimit - spent,
        dailyLimit: dailyLimit,
      ),
    );
  }

  /// This account's quota memory; null (previews, tests, no cache) keeps
  /// nothing between app starts.
  CoachQuotaMemory? quotaMemory;

  /// The memory seeded [serverDailyLimit] already in this app run.
  bool _gedaechtnisGelesen = false;

  /// Upper bound for a memory read: the account cache may still be opening,
  /// and the quota load must not wait on it for long.
  static const Duration _gedaechtnisFrist = Duration(seconds: 2);

  /// The remembered record, or null when there is none or it is unreadable.
  Future<({int dailyLimit, int used, String day})?> _gemerktLesen() async {
    final memory = quotaMemory;
    if (memory == null) return null;
    try {
      final json = await memory.readCoachQuota().timeout(_gedaechtnisFrist);
      final limit = json?['daily_limit'];
      final used = json?['used'];
      final day = json?['day'];
      if (limit is! int || limit <= 0 || used is! int || day is! String) {
        return null;
      }
      return (dailyLimit: limit, used: used.clamp(0, limit), day: day);
    } catch (_) {
      return null;
    }
  }

  /// Seeds [serverDailyLimit] from the memory once, before the first quota
  /// read: a cold start then asks with the limit the server named last time
  /// instead of an assumption, and a used-up day locks again.
  Future<void> _limitAusGedaechtnis() async {
    if (_gedaechtnisGelesen || _serverTageslimit != null) return;
    _gedaechtnisGelesen = true;
    final gemerkt = await _gemerktLesen();
    if (_serverTageslimit == null) _tageslimitMerken(gemerkt?.dailyLimit);
  }

  /// Keeps [quota] for the next cold start, tagged with the UTC quota day.
  /// Only a server-named limit is kept; best effort, a failing memory
  /// changes nothing here.
  void rememberQuota(ChatQuotaSnapshot quota) {
    final memory = quotaMemory;
    if (memory == null || quota.limitAssumed || quota.dailyLimit <= 0) return;
    unawaited(
      memory
          .writeCoachQuota(<String, dynamic>{
            'daily_limit': quota.dailyLimit,
            'used': quota.used,
            'day': coachQuotaDay(clock.now()),
          })
          .catchError((Object _) {}),
    );
  }

  /// Today's quota as this account last saw it, for a cold start without the
  /// quota RPC; null when the memory holds nothing for the current UTC quota
  /// day. Never throws.
  Future<ChatQuotaSnapshot?> rememberedQuotaToday() async {
    final gemerkt = await _gemerktLesen();
    if (gemerkt == null) return null;
    if (_serverTageslimit == null) _tageslimitMerken(gemerkt.dailyLimit);
    if (gemerkt.day != coachQuotaDay(clock.now())) return null;
    return ChatQuotaSnapshot(
      used: gemerkt.used,
      remaining: gemerkt.dailyLimit - gemerkt.used,
      dailyLimit: gemerkt.dailyLimit,
    );
  }

  /// Runs [aufruf] under [frist].
  ///
  /// Two layers on purpose: `abortSignal` (functions_client 2.7.1) actually
  /// cancels the request, and the outer `timeout` guarantees the future
  /// completes even where the trigger is ignored. The timer is cancelled on
  /// every exit, so no pending timer leaks into a widget test.
  Future<T> _mitFrist<T>(
    Duration frist,
    Future<T> Function(Future<void> abbruch) aufruf,
  ) {
    final abbruch = Completer<void>();
    final wecker = Timer(frist, () {
      if (!abbruch.isCompleted) abbruch.complete();
    });
    return aufruf(abbruch.future)
        .timeout(frist + _fristPuffer)
        .whenComplete(wecker.cancel);
  }

  // -------------------------------------------------------------------------
  // After the deadline: did the request land anyway?
  // -------------------------------------------------------------------------
  /// Clock-skew allowance for [_nachzuegler].
  ///
  /// `created_at` is server time, the send started on the device clock. Wide
  /// enough that a few minutes of skew never hide a real straggler, narrow
  /// enough that the same question asked earlier today is never replayed as the
  /// answer to this one.
  static const Duration _uhrenversatz = Duration(minutes: 5);

  /// The answer to [gesendet] when the server finished after the client gave
  /// up — null if it did not, or if that cannot be established.
  ///
  /// A deadline hit says nothing about whether the request died. The function
  /// claims the non-refundable daily slot BEFORE the first provider call and
  /// has no total budget, so a cut-off connection typically leaves a spent
  /// slot, a fully persisted exchange, and nothing missing but the response.
  /// Reporting "not sent" then invites a retry that claims a SECOND of the five
  /// daily slots and writes the same question into the transcript twice.
  ///
  /// So the transcript gets asked before the timeout is reported. Accepted only
  /// when the last two rows of the session are exactly this question and an
  /// answer to it, and that answer is young enough to belong to this attempt.
  /// Anything else — a failing lookup included — returns null and the timeout
  /// stands: missing proof is not proof of the opposite.
  ///
  /// A connection that dies mid-request is the same case: functions_client
  /// wraps every transport error up to the response HEADERS, and coach-chat
  /// sends those only once its work is done (buffered modes) or under way
  /// (stream). Either way the server finishes without the client: it reads
  /// the provider to the end, stores an approved answer and keeps the slot
  /// spent (for the stream since COACH-4). A network switch or iOS reclaiming
  /// a backgrounded app's socket therefore leaves an answer that reaches the
  /// transcript once the provider is done. [verbindungWeg] callers ask too —
  /// with one attempt per check, because offline the lookup fails as well and
  /// PostgREST's GET backoff would hold the error back for seconds.
  ///
  /// A check that finds the question stored but no answer yet does not end
  /// the request: with an [answerWaiter] installed it checks again every
  /// [_nachfrageAbstand] until [frist] after [begonnen] — the request's own
  /// deadline, the ledger of everything the server may still spend on it
  /// (provider caps, the persist deadline, its hops). The caller keeps its
  /// waiting state meanwhile; an answer that never comes ends in the usual
  /// error. Only a question the transcript PROVES stored opens that wait; a
  /// failing first lookup (offline, never sent) reports at once as before.
  /// [pruefen] runs after every await (the account fence of plan and log).
  Future<ChatMessage?> _nachzuegler({
    required String sessionId,
    required String gesendet,
    required DateTime begonnen,
    Duration? frist,
    Future<List<ChatMessage>> Function()? historyLoader,
    void Function()? pruefen,
  }) async {
    final bis = frist == null ? null : begonnen.add(frist);
    var frageGespeichert = false;
    for (;;) {
      final befund = await _transkriptBefund(
        sessionId: sessionId,
        gesendet: gesendet,
        begonnen: begonnen,
        historyLoader: historyLoader,
      );
      pruefen?.call();
      if (befund.antwort != null) return befund.antwort;
      if (befund.frageOffen) {
        frageGespeichert = true;
      } else if (!befund.unbekannt || !frageGespeichert) {
        // A failed lookup only keeps a wait going that a stored question
        // already opened; on its own it proves nothing.
        return null;
      }
      final waiter = answerWaiter;
      final rest = bis?.difference(clock.now());
      if (waiter == null || rest == null || rest <= Duration.zero) return null;
      final pause = rest < _nachfrageAbstand ? rest : _nachfrageAbstand;
      if (!await waiter.pause(sessionId, pause)) return null;
      pruefen?.call();
    }
  }

  /// Pause between two transcript checks while a stored question waits for
  /// its answer ([_nachzuegler]).
  static const Duration _nachfrageAbstand = Duration(seconds: 3);

  /// Holds a lost request open while its stored answer may still arrive; see
  /// [_nachzuegler]. The coach screen installs one (it pauses in the
  /// background and stops on session or account change). Null keeps the
  /// single lookup.
  CoachAnswerWaiter? answerWaiter;

  /// One transcript check for [_nachzuegler].
  Future<_Transkriptbefund> _transkriptBefund({
    required String sessionId,
    required String gesendet,
    required DateTime begonnen,
    Future<List<ChatMessage>> Function()? historyLoader,
  }) async {
    final List<ChatMessage> verlauf;
    try {
      verlauf = await (historyLoader?.call() ?? loadHistory(sessionId, limit: 2));
    } catch (_) {
      // Already logged and reported by loadHistory; here it only means the
      // straggler cannot be proven.
      return const _Transkriptbefund.unbekannt();
    }
    final grenze = begonnen.subtract(_uhrenversatz);
    bool istFrage(ChatMessage m) =>
        m.role == ChatRole.user &&
        m.content.trim() == gesendet.trim() &&
        !m.createdAt.isBefore(grenze);
    if (verlauf.isEmpty) return const _Transkriptbefund.keiner();
    final letzte = verlauf.last;
    // Stored, not answered yet: the server may still be writing.
    if (istFrage(letzte)) return const _Transkriptbefund.offen();
    if (verlauf.length < 2) return const _Transkriptbefund.keiner();
    final frage = verlauf[verlauf.length - 2];
    if (letzte.role != ChatRole.assistant || frage.role != ChatRole.user) {
      return const _Transkriptbefund.keiner();
    }
    if (frage.content.trim() != gesendet.trim()) {
      return const _Transkriptbefund.keiner();
    }
    if (letzte.content.trim().isEmpty) return const _Transkriptbefund.keiner();
    if (letzte.createdAt.isBefore(grenze)) {
      return const _Transkriptbefund.keiner();
    }
    return _Transkriptbefund.beantwortet(letzte);
  }

  /// The deadline's verdict for [send]: the straggler if the server finished
  /// anyway, otherwise the timeout the caller has always seen.
  ///
  /// `remaining` and `dailyLimit` stay null on purpose. Both are unknown here,
  /// and the screen reads a null `remaining` as "keep the counter you have"
  /// and asks the server for a fresh one in the background. Fetching it here
  /// would add a second round trip to an already slow request.
  Future<CoachChatReply> _antwortNachFrist(
    String sessionId,
    String gesendet,
    DateTime begonnen, {
    bool verbindungWeg = false,
  }) async {
    final antwort = await _nachzuegler(
      sessionId: sessionId,
      gesendet: gesendet,
      begonnen: begonnen,
      frist: _chatFrist,
      historyLoader: _stragglerLoader(sessionId, verbindungWeg),
    );
    if (antwort == null) throw CoachChatException(_unbewiesen(verbindungWeg));
    return CoachChatReply(
      reply: antwort.content,
      refusal: antwort.refusal,
      sessionId: sessionId,
    );
  }

  /// [requestRecipe]'s counterpart to [_antwortNachFrist].
  ///
  /// The persisted row carries the recipe JSON but never the image
  /// (`handleRecipeMode` stores none, same rule as for user photos), so the
  /// card comes back without its picture — the placeholder state a second
  /// device shows anyway. A row that is neither a refusal nor a recipe is no
  /// answer to a wish, so the timeout stands.
  Future<CoachRecipeReply> _rezeptNachFrist(
    String sessionId,
    String wunsch,
    DateTime begonnen, {
    bool verbindungWeg = false,
  }) async {
    final antwort = await _nachzuegler(
      sessionId: sessionId,
      gesendet: wunsch,
      begonnen: begonnen,
      frist: _rezeptFrist,
      historyLoader: _stragglerLoader(sessionId, verbindungWeg),
    );
    final vorschlag = antwort?.recipeProposal;
    if (antwort == null || (vorschlag == null && !antwort.refusal)) {
      throw CoachChatException(_unbewiesen(verbindungWeg));
    }
    return CoachRecipeReply(
      reply: antwort.content,
      refusal: antwort.refusal,
      proposal: vorschlag,
      sessionId: sessionId,
      // Key of the local image store. The bytes are gone with the response, so
      // the card renders its placeholder until /recipe runs again.
      assistantMessageId: antwort.id.isEmpty ? null : antwort.id,
      // Free: the stored row says so, the card shows "KI-Bild mit Premium".
      imageLocked: vorschlag != null && antwort.recipeImageLocked,
    );
  }

  /// The transcript read for a straggler: the default (with PostgREST's
  /// retries) after a deadline, a single attempt after a lost connection.
  Future<List<ChatMessage>> Function()? _stragglerLoader(
    String sessionId,
    bool verbindungWeg,
  ) => verbindungWeg
      ? () => _readHistory(sessionId, limit: 2, retry: false)
      : null;

  /// The error that stands when no straggler proves an answer.
  String _unbewiesen(bool verbindungWeg) => verbindungWeg
      ? _l10n.coachErrorNoConnection
      : _l10n.coachErrorTimeout;

  /// Locale pack for the user-visible fallback error texts. Set via setter
  /// rather than a `send()` parameter so test doubles overriding `send` stay
  /// unchanged; the screen refreshes `context.l10n` before each send (not in
  /// initState). Defaults to German so context-free callers still work.
  AppLocalizations _l10n = deL10n;

  set l10n(AppLocalizations value) => _l10n = value;

  /// Request locale for the edge function; same normalisation as
  /// [requestRecipe]. Anything but `en` falls back to `de` server-side anyway.
  String get _localeCode => _requestLocale(_l10n.localeName);

  static String _requestLocale(String locale) =>
      locale.toLowerCase().startsWith('en') ? 'en' : 'de';

  // -------------------------------------------------------------------------
  // Diagnostics
  // -------------------------------------------------------------------------
  /// Reports a failure path to the [CrashReporter], but only if it means
  /// something. Without this the coach would be the one area of the app whose
  /// outages are invisible in production.
  ///
  /// Network errors are filtered out, same classification as
  /// [CrashReporter.captureSyncFailure]: opening the coach fires three
  /// requests, so offline use would drain the Sentry quota.
  ///
  /// [operation] must always be a source literal — it becomes the Sentry
  /// `context` tag, and message texts, titles or ids must never reach a report
  /// (health data).
  static void _melde(String operation, Object error, StackTrace stack) {
    if (isNetworkSyncError(error)) return;
    unawaited(CrashReporter.capture(error, stack, context: operation));
  }

  /// Whether an edge-function error status describes an incident.
  ///
  /// 401/403 (session expired), 413 (image too large) and 429 (daily limit or
  /// burst brake) are intended responses shown in the banner, so reporting
  /// them would be user-proportional noise. Everything else, 5xx above all,
  /// is the outage nobody else sees.
  static bool _statusIstVorfall(int status) =>
      status != 401 && status != 403 && status != 413 && status != 429;

  // -------------------------------------------------------------------------
  // Sessions
  // -------------------------------------------------------------------------
  /// The user's sessions.
  ///
  /// Throws [CoachDataUnavailable] instead of returning an empty list on
  /// error: "offline" and "no conversations yet" are different statements,
  /// and the empty list made the sessions sheet clear itself.
  Future<List<ChatSession>> loadSessions() async {
    final dynamic res;
    try {
      res = await userRpc(_client, _userId, 'list_chat_sessions');
    } catch (e, stack) {
      dev.log(
        'CoachChatService.loadSessions failed',
        error: e,
        stackTrace: stack,
        name: 'eatova.coach',
      );
      _melde('coach.loadSessions', e, stack);
      throw CoachDataUnavailable('Sessionliste nicht abrufbar', e);
    }
    if (res is! List) {
      dev.log(
        'CoachChatService.loadSessions: unerwartete Form ${res.runtimeType}',
        name: 'eatova.coach',
      );
      // Broken contract, never a network error: the RPC returns a table. The
      // runtime type stays in the local log; the report has the `context` tag.
      const fehler = CoachDataUnavailable('Sessionliste in unerwarteter Form');
      _melde('coach.loadSessions.form', fehler, StackTrace.current);
      throw fehler;
    }
    return res
        .map<ChatSession>((row) =>
            ChatSession.fromRow((row as Map).cast<String, dynamic>()))
        .toList();
  }

  /// Returns the default session id, creating one if needed.
  Future<String?> ensureDefaultSession() async {
    try {
      final res = await userRpc(
        _client,
        _userId,
        'ensure_default_chat_session',
      );
      if (res is String) return res;
      if (res is List && res.isNotEmpty) return res.first.toString();
      return null;
    } catch (e, stack) {
      dev.log(
        'CoachChatService.ensureDefaultSession failed',
        error: e,
        stackTrace: stack,
        name: 'eatova.coach',
      );
      // A `null` return locks the composer for the rest of the app run (the
      // screen has no session), so this needs more than a local log.
      _melde('coach.ensureDefaultSession', e, stack);
      return null;
    }
  }

  /// [title] is the localized placeholder (`coachSessionDefaultTitle`); the
  /// server replaces it with an auto title after the first question.
  Future<String?> createSession({required String title}) async {
    try {
      final res = await userRpc(
        _client,
        _userId,
        'create_chat_session',
        params: {'p_title': title},
      );
      if (res is String) return res;
      if (res is List && res.isNotEmpty) return res.first.toString();
      return null;
    } catch (e, stack) {
      dev.log(
        'CoachChatService.createSession failed',
        error: e,
        stackTrace: stack,
        name: 'eatova.coach',
      );
      _melde('coach.createSession', e, stack);
      return null;
    }
  }

  /// Throws [CoachDataUnavailable] on failure, like loadSessions and friends:
  /// a `Future<void>` that completes asserts "deleted" to the caller, so a
  /// swallowed error would let the screen continue as if it succeeded.
  Future<void> deleteSession(String sessionId) async {
    try {
      await userRpc(
        _client,
        _userId,
        'delete_chat_session',
        params: {'p_session_id': sessionId},
      );
    } catch (e, stack) {
      dev.log(
        'CoachChatService.deleteSession failed',
        error: e,
        stackTrace: stack,
        name: 'eatova.coach',
      );
      _melde('coach.deleteSession', e, stack);
      throw CoachDataUnavailable('Loeschen fehlgeschlagen', e);
    }
  }

  // -------------------------------------------------------------------------
  // History / quota / send
  // -------------------------------------------------------------------------
  /// Last n messages of one session, in chronological order.
  Future<List<ChatMessage>> loadHistory(
    String sessionId, {
    int limit = 100,
  }) => _readHistory(sessionId, limit: limit);

  Future<List<ChatMessage>> _readHistory(
    String sessionId, {
    required int limit,
    String? authorization,
    bool retry = true,
  }) async {
    try {
      var request = _client
          .from('chat_messages')
          // Proposals survive reload; neither query nor parser saves a plan.
          .select(
            'id, role, content, refusal, created_at, recipe, training_plan, '
            'workout_log',
          )
          .eq('user_id', _userId)
          .eq('session_id', sessionId)
          .inFilter('role', ['user', 'assistant'])
          .order('created_at', ascending: false)
          .limit(limit);
      if (!retry) request = request.retry(enabled: false);
      final rows = await (authorization == null
          ? request
          : request.setHeader('Authorization', authorization));
      final list = rows.map<ChatMessage>((row) {
        return ChatMessage.fromRow((row as Map).cast<String, dynamic>());
      }).toList();
      return list.reversed.toList();
    } catch (e, stack) {
      dev.log(
        'CoachChatService.loadHistory failed',
        error: e,
        stackTrace: stack,
        name: 'eatova.coach',
      );
      _melde('coach.loadHistory', e, stack);
      // Never return an empty list here: the screen would render the empty
      // state and the user would see their history as deleted.
      throw CoachDataUnavailable('Verlauf nicht abrufbar', e);
    }
  }

  /// The daily counter as the server reports it.
  ///
  /// `p_daily_limit` is display arithmetic only: the RPC is read-only and
  /// derives `remaining` from the passed value and echoes it back. The limit
  /// is enforced server-side via `claim_chat_quota` (service_role only)
  /// against the plan's `coach_daily` (resolved per request via
  /// `resolve_plan`), which this RPC never sees — so the only reliable limit
  /// is the one a function answer named, kept in [serverDailyLimit]. Until
  /// then the request goes out with the client's assumption and the
  /// snapshot says so via [ChatQuotaSnapshot.limitAssumed].
  ///
  /// Throws [CoachDataUnavailable] if the RPC fails or returns no usable
  /// numbers — inventing a full quota there would lift an existing lock.
  Future<ChatQuotaSnapshot> loadQuotaToday() async {
    await _limitAusGedaechtnis();
    final bekannt = _serverTageslimit;
    final dynamic res;
    try {
      res = await userRpc(
        _client,
        _userId,
        'get_chat_quota_today',
        params: {
          'p_daily_limit': bekannt ?? ChatQuotaSnapshot.standardTageslimit,
        },
      );
    } catch (e, stack) {
      dev.log(
        'CoachChatService.loadQuotaToday failed',
        error: e,
        stackTrace: stack,
        name: 'eatova.coach',
      );
      _melde('coach.loadQuotaToday', e, stack);
      throw CoachDataUnavailable('Tageszaehler nicht abrufbar', e);
    }
    // A table-returning RPC arrives as a list.
    var row = const <String, dynamic>{};
    if (res is List && res.isNotEmpty && res.first is Map) {
      row = (res.first as Map).cast<String, dynamic>();
    } else if (res is Map) {
      row = res.cast<String, dynamic>();
    }
    final used = (row['used'] as num?)?.toInt();
    final remaining = (row['remaining'] as num?)?.toInt();
    final dailyLimit = (row['daily_limit'] as num?)?.toInt();
    if (used == null || remaining == null || dailyLimit == null) {
      dev.log(
        'CoachChatService.loadQuotaToday: Antwort ohne verwertbare Zahlen',
        name: 'eatova.coach',
      );
      // Broken contract again: the RPC answered without the columns its
      // signature promises. Typical after a migration, so report it.
      const fehler =
          CoachDataUnavailable('Tageszaehler ohne verwertbare Zahlen');
      _melde('coach.loadQuotaToday.form', fehler, StackTrace.current);
      throw fehler;
    }
    final snapshot = ChatQuotaSnapshot(
      used: used,
      remaining: remaining,
      dailyLimit: dailyLimit,
      // `daily_limit` is the echo of what we just sent, so it is only a server
      // statement once the server itself named a limit (now or, through the
      // account's memory, on an earlier run).
      limitAssumed: bekannt == null,
    );
    rememberQuota(snapshot);
    return snapshot;
  }

  /// Sends the user message to the edge function.
  ///
  /// All error handling sits in the `on Functions*` arms: functions_client
  /// throws on non-2xx rather than exposing a status. Only a 429 carrying
  /// `error: quota_exceeded` becomes [CoachQuotaExceeded]; everything else,
  /// including a burst-limit 429, becomes a displayable [CoachChatException].
  /// A compressed image may be attached as base64; vision and safety logic
  /// stay server-side.
  ///
  /// [onPartialReply] receives the answer WHILE it is being written, each call
  /// carrying everything assembled so far. It is a live preview and nothing
  /// else: the returned [CoachChatReply.reply] is the server's `done` payload
  /// and supersedes it — the ellipsis for a cut-off answer, the prompt-leak
  /// replacement and every refusal exist only there. A stream with ZERO
  /// previews is normal, not broken: that is what every refusal looks like.
  Future<CoachChatReply> send(
    String message, {
    required String sessionId,
    String? imageBase64,
    String? imageMimeType,
    String? userContext,
    void Function(String text)? onPartialReply,
  }) async {
    // Reference point for [_nachzuegler]: everything it may accept as this
    // request's answer has to be younger than the request itself.
    final begonnen = clock.now();
    try {
      final reply = await _mitFrist(_chatFrist, (abbruch) async {
        final res = await _client.functions.invoke(
          'coach-chat',
          // B7 — the streaming opt-in. Deliberately still `invoke()`:
          // functions_client 2.7.1 hands the LIVE body through for a 2xx
          // `text/event-stream` (functions_client.dart: `data =
          // response.stream`), so the JWT plus apikey headers, the abort
          // signal and the whole `on Functions*` mapping keep working exactly
          // as before and only the body reading changes.
          // Accept-Language: the only locale the function can read before the
          // body, for its pre-body rate-limit replies.
          headers: {
            'Accept': 'text/event-stream',
            'Accept-Language': _localeCode,
          },
          body: {
            'message': message,
            'session_id': sessionId,
            'locale': _localeCode,
            if (imageBase64 != null && imageBase64.isNotEmpty)
              'image_base64': imageBase64,
            if (imageMimeType != null && imageMimeType.isNotEmpty)
              'image_mime_type': imageMimeType,
            if (userContext != null && userContext.trim().isNotEmpty)
              'user_context': userContext.trim(),
          },
          abortSignal: abbruch,
        );
        // Reaching this point means 2xx: functions_client throws on any other
        // status, so error handling lives only in the `on Functions*` arms.
        final data = res.data;
        // The fallback, and it is not optional: everything the server decides
        // BEFORE the answer call keeps its buffered JSON even though we asked
        // for a stream — refusals, recipe mode, and every function deployment
        // that predates streaming. This is also the rollback path, so it stays
        // the one that parses the payload for both.
        if (data is! Stream<List<int>>) {
          return _antwortAusNutzlast(
            data is Map ? data : const <dynamic, dynamic>{},
            sessionId,
          );
        }
        // The read happens INSIDE `_mitFrist`: with a stream the future is
        // done once the headers land, so a deadline around `invoke()` alone
        // would cover nothing at all.
        return _stromAuswerten(
          await _sseLesen(data, onPartialReply),
          sessionId,
        );
      });
      _tageslimitMerken(reply.dailyLimit, startedAt: begonnen);
      return reply;
    } on CoachQuotaExceeded {
      rethrow;
    } on CoachChatException {
      rethrow;
    } on TimeoutException catch (e, stack) {
      // Deadline hit. Deliberately unreported, like the offline case: a slow
      // network or a slow provider is not an outage only we can see. Whether
      // this is an error at all is decided by the transcript, not by the clock.
      _logSendFailure(e, stack);
      return _antwortNachFrist(sessionId, message, begonnen);
    } on RequestAbortedException catch (e, stack) {
      // Same deadline, taken by the abort signal instead of the timeout.
      _logSendFailure(e, stack);
      return _antwortNachFrist(sessionId, message, begonnen);
    } on FunctionsHttpException catch (e, stack) {
      // The edge function itself answered with a non-2xx status.
      _logSendFailure(e, stack);
      if (_statusIstVorfall(e.status)) _melde('coach.send.http', e, stack);
      throw _failureForStatus(e.status, e.details);
    } on FunctionsRelayException catch (e, stack) {
      // The Supabase relay in front of the function aborted, so the function
      // never ran and the body carries no domain meaning: always infra.
      _logSendFailure(e, stack);
      _melde('coach.send.relay', e, stack);
      throw CoachChatException(_unreachableMessage);
    } on FunctionsFetchException catch (e, stack) {
      // Offline, or a connection lost before the response headers — after
      // the server may have taken the question ([_nachzuegler]). Deliberately
      // unreported: a type [isNetworkSyncError] does not recognise.
      _logSendFailure(e, stack);
      return _antwortNachFrist(sessionId, message, begonnen,
          verbindungWeg: true);
    } on http.ClientException catch (e, stack) {
      // Only reachable on the streamed body: functions_client wraps a transport
      // error into [FunctionsFetchException] while it opens the request, but
      // the socket now stays open long past that, and a connection dropped
      // mid-answer arrives raw. Handled like it and equally unreported — it is
      // the same event, just later. Must stay BELOW the
      // [RequestAbortedException] arm: that one is a ClientException subclass
      // and keeps the deadline's timeout text.
      _logSendFailure(e, stack);
      return _antwortNachFrist(sessionId, message, begonnen,
          verbindungWeg: true);
    } catch (e, stack) {
      _logSendFailure(e, stack);
      _melde('coach.send.unbekannt', e, stack);
      throw CoachChatException(_unreachableMessage);
    }
  }

  /// Turns one buffered `coach-chat` body into the reply.
  ///
  /// Shared by the buffered path and the stream's `done` event on purpose: the
  /// server sends the IDENTICAL object in both (handler_stream_test.ts pins
  /// that byte for byte), so a single parser is what keeps the two wire shapes
  /// from drifting apart.
  CoachChatReply _antwortAusNutzlast(
    Map<dynamic, dynamic> map,
    String sessionId,
  ) {
    final reply = map['reply'] is String ? (map['reply'] as String).trim() : '';
    if (reply.isEmpty) {
      // 2xx without text: a broken contract, and the only failure here that
      // no status reveals.
      final leer = CoachChatException(_l10n.coachErrorEmptyReply);
      _melde('coach.send.leereAntwort', leer, StackTrace.current);
      throw leer;
    }
    final dailyLimit =
        map['daily_limit'] is num ? (map['daily_limit'] as num).toInt() : null;
    return CoachChatReply(
      reply: reply,
      refusal: map['refusal'] == true,
      refusalReason: map['refusal_reason']?.toString(),
      // An omitted `remaining` stays null, and the screen reads null as "keep
      // the counter you have". Never 0 — that would lock the composer.
      remaining:
          map['remaining'] is num ? (map['remaining'] as num).toInt() : null,
      dailyLimit: dailyLimit,
      sessionId: map['session_id']?.toString() ?? sessionId,
    );
  }

  /// The verdict on a finished SSE response.
  CoachChatReply _stromAuswerten(_SseAntwort strom, String sessionId) {
    // `done` is AUTHORITATIVE and supersedes the concatenated deltas: the
    // ellipsis for a length-capped answer, the prompt-leak replacement and
    // every refusal exist only in it. Its payload is the buffered body, so the
    // same parser finishes the job.
    final done = strom.done;
    if (done != null) return _antwortAusNutzlast(done, sessionId);

    final geliefert = strom.text.trim();
    final fehler = strom.fehler;
    if (geliefert.isEmpty) {
      if (fehler == null) {
        // A 2xx that carried no usable frame at all. Same broken contract as a
        // buffered 200 without text, and the only failure here no status
        // reveals — so it keeps that name and that report.
        final leer = CoachChatException(_l10n.coachErrorEmptyReply);
        _melde('coach.send.leereAntwort', leer, StackTrace.current);
        throw leer;
      }
      // The server named the failure and delivered nothing, so it gave the
      // daily slot back on exactly this path — the caller's retry button is
      // right. Same text a buffered 502/504 produces.
      _melde(
        'coach.send.stream',
        StateError('coach stream ended empty: $fehler'),
        StackTrace.current,
      );
      throw CoachChatException(_unreachableMessage);
    }
    // Content went out and the stream then broke. The slot stays spent and the
    // server persisted exactly this partial text, so throwing here would show
    // an error next to an answer the transcript already holds — and the retry
    // would buy a second of the five daily slots for a question already asked.
    _melde(
      'coach.send.stream',
      StateError('coach stream cut after content: $fehler'),
      StackTrace.current,
    );
    final meta = strom.meta;
    final dailyLimit =
        meta['daily_limit'] is num ? (meta['daily_limit'] as num).toInt() : null;
    return CoachChatReply(
      reply: geliefert,
      refusal: false,
      // Same rule as the buffered body: `meta` OMITS an unknown remaining
      // rather than sending null, and null means "keep the counter you have".
      remaining:
          meta['remaining'] is num ? (meta['remaining'] as num).toInt() : null,
      dailyLimit: dailyLimit,
      sessionId: meta['session_id']?.toString() ?? sessionId,
    );
  }

  /// /rezept: has the function generate a recipe plus image (`mode: "recipe"`).
  /// Costs one daily coach slot.
  ///
  /// The function only returns data; saving happens client-side after the user
  /// confirms in the sheet. Error mapping is identical to [send].
  ///
  /// Deliberately no `user_context`: `handleRecipeMode` takes eight parameters
  /// and none of them is the context, so weight, target weight, daily balance
  /// and the names of today's logged foods travelled to the server without
  /// ever being read. Data minimisation beats sending on spec — making the
  /// recipe respect the remaining balance is a server change and a product
  /// decision, not a client one. The one exception is
  /// [requestRecipeWithPreferences].
  Future<CoachRecipeReply> requestRecipe(
    String wish, {
    required String sessionId,
    required String locale,
  }) => _requestRecipe(wish, sessionId: sessionId, locale: locale);

  /// [requestRecipe] with the user's food preferences (C3): diet, avoided
  /// foods and dislikes as their own narrow `preferences` field, which the
  /// recipe prompt reads as hard requirements. Nothing else of the profile
  /// travels; empty preferences send no field at all.
  Future<CoachRecipeReply> requestRecipeWithPreferences(
    String wish, {
    required String sessionId,
    required String locale,
    required FoodPreferences preferences,
  }) => _requestRecipe(
    wish,
    sessionId: sessionId,
    locale: locale,
    preferences: preferences,
  );

  Future<CoachRecipeReply> _requestRecipe(
    String wish, {
    required String sessionId,
    required String locale,
    FoodPreferences? preferences,
  }) async {
    // As in [send]: reference point for [_nachzuegler].
    final begonnen = clock.now();
    try {
      final res = await _mitFrist(
        _rezeptFrist,
        (abbruch) => _client.functions.invoke(
          'coach-chat',
          headers: {'Accept-Language': _requestLocale(locale)},
          body: {
            'message': wish,
            'mode': 'recipe',
            'locale': _requestLocale(locale),
            'session_id': sessionId,
            if (preferences != null && !preferences.isEmpty)
              'preferences': recipePreferencesPayload(preferences),
          },
          abortSignal: abbruch,
        ),
      );
      final data = res.data;
      final map = data is Map ? data : const <dynamic, dynamic>{};
      final reply =
          map['reply'] is String ? (map['reply'] as String).trim() : '';
      final refusal = map['refusal'] == true;

      // Broken base64 costs the image only, never the recipe.
      Uint8List? imageBytes;
      final rawImage = map['image_base64'];
      if (rawImage is String && rawImage.isNotEmpty) {
        try {
          // 2-3 MB of base64: decoded off the UI isolate.
          imageBytes = await compute(base64Decode, rawImage);
        } catch (_) {
          imageBytes = null;
        }
      }

      CoachRecipeProposal? proposal;
      final rawRecipe = map['recipe'];
      if (!refusal && rawRecipe is Map) {
        proposal = CoachRecipeProposal.fromJson(
          rawRecipe,
          imageBytes: imageBytes,
        );
      }
      // A 200 with neither a usable recipe nor a refusal is not an answer.
      if (reply.isEmpty || (!refusal && proposal == null)) {
        final leer = CoachChatException(_l10n.coachErrorEmptyReply);
        _melde('coach.recipe.leereAntwort', leer, StackTrace.current);
        throw leer;
      }
      final dailyLimit =
          map['daily_limit'] is num ? (map['daily_limit'] as num).toInt() : null;
      _tageslimitMerken(dailyLimit, startedAt: begonnen);
      return CoachRecipeReply(
        reply: reply,
        refusal: refusal,
        proposal: proposal,
        remaining: map['remaining'] is num
            ? (map['remaining'] as num).toInt()
            : null,
        dailyLimit: dailyLimit,
        sessionId: map['session_id']?.toString() ?? sessionId,
        // Key for the local image store; absent on older function deployments
        // or if the insert failed.
        assistantMessageId: map['assistant_message_id'] is String
            ? map['assistant_message_id'] as String
            : null,
        imageLocked: proposal != null && map['image_locked'] == true,
      );
    } on CoachQuotaExceeded {
      rethrow;
    } on CoachChatException {
      rethrow;
    } on TimeoutException catch (e, stack) {
      // As in [send]: the deadline, deliberately unreported, and the transcript
      // decides whether the slot was spent for nothing.
      _logSendFailure(e, stack);
      return _rezeptNachFrist(sessionId, wish, begonnen);
    } on RequestAbortedException catch (e, stack) {
      _logSendFailure(e, stack);
      return _rezeptNachFrist(sessionId, wish, begonnen);
    } on FunctionsHttpException catch (e, stack) {
      _logSendFailure(e, stack);
      if (_statusIstVorfall(e.status)) _melde('coach.recipe.http', e, stack);
      throw _failureForStatus(e.status, e.details);
    } on FunctionsRelayException catch (e, stack) {
      _logSendFailure(e, stack);
      _melde('coach.recipe.relay', e, stack);
      throw CoachChatException(_unreachableMessage);
    } on FunctionsFetchException catch (e, stack) {
      // As in [send], deliberately unreported. The server sends its headers
      // only after the draft, the image and the stored row: this is the
      // window an app switch during a long /recipe falls into.
      _logSendFailure(e, stack);
      return _rezeptNachFrist(sessionId, wish, begonnen, verbindungWeg: true);
    } on http.ClientException catch (e, stack) {
      // The buffered body broke while it downloaded (a 2-3 MB image rides
      // along); the row was stored before the first byte. Below the
      // [RequestAbortedException] arm, as in [send].
      _logSendFailure(e, stack);
      return _rezeptNachFrist(sessionId, wish, begonnen, verbindungWeg: true);
    } catch (e, stack) {
      _logSendFailure(e, stack);
      _melde('coach.recipe.unbekannt', e, stack);
      throw CoachChatException(_unreachableMessage);
    }
  }

  /// Generates a validated training draft for explicit review and adoption.
  /// No training data is written here. A partial stream is never a plan.
  Future<CoachPlanReply> requestPlan(
    String wish, {
    required String sessionId,
    required String locale,
  }) => _requestPlan(wish, sessionId: sessionId, locale: locale);

  /// Uses only the brief and selected snapshot explicitly approved for this send.
  Future<CoachPlanReply> requestPlanWithContext(
    String wish, {
    required String sessionId,
    required String locale,
    required CoachTrainingContext trainingContext,
  }) => _requestPlan(
    wish,
    sessionId: sessionId,
    locale: locale,
    trainingContext: trainingContext,
  );

  Future<CoachPlanReply> _requestPlan(
    String wish, {
    required String sessionId,
    required String locale,
    CoachTrainingContext? trainingContext,
  }) {
    final discussion = trainingContext?.intent == CoachTrainingIntent.discuss;
    return _fencedRequest(
      deadline: _planFrist,
      locale: locale,
      body: () => {
        'message': wish,
        'mode': discussion ? 'chat' : 'plan',
        'locale': _requestLocale(locale),
        'session_id': sessionId,
        if (trainingContext != null)
          'training_context': trainingContext.toJson(),
      },
      tags: _planTags,
      parse: (payload, startedAt) =>
          _planFromPayload(payload, sessionId, startedAt, discussion: discussion),
      afterDeadline: (startedAt, authorization, verifyIdentity, lost) =>
          _planAfterDeadline(
            sessionId, wish, startedAt, authorization, verifyIdentity, lost,
            discussion: discussion,
          ),
    );
  }

  /// /log: turns a finished workout into a validated draft (spec C1/C2). One
  /// daily Coach slot. No training data is written here: the history row
  /// comes only from the review sheet's explicit Add. `local_date` is the
  /// device's calendar day, against which the server resolves "today" and
  /// "yesterday".
  Future<CoachWorkoutLogReply> requestWorkoutLog(
    String wish, {
    required String sessionId,
    required String locale,
  }) => _fencedRequest(
    deadline: _logFrist,
    locale: locale,
    body: () => {
      'message': wish,
      'mode': 'log',
      'local_date': localDayKey(clock.now()),
      'locale': _requestLocale(locale),
      'session_id': sessionId,
    },
    tags: const _RequestTags(
      http: 'coach.workoutLog.http',
      relay: 'coach.workoutLog.relay',
      unknown: 'coach.workoutLog.unbekannt',
    ),
    parse: (payload, startedAt) =>
        _workoutLogFromPayload(payload, sessionId, startedAt),
    afterDeadline: (startedAt, authorization, verifyIdentity, lost) =>
        _workoutLogAfterDeadline(
          sessionId, wish, startedAt, authorization, verifyIdentity, lost,
        ),
    failureForStatus: _workoutLogFailure,
  );

  static const _planTags = _RequestTags(
    http: 'coach.plan.http',
    relay: 'coach.plan.relay',
    unknown: 'coach.plan.unbekannt',
  );

  /// Test seam: the fence of [requestPlan] and [requestWorkoutLog] with a
  /// caller-built [body], so a test can show that a body which fails to
  /// build still ends as a mapped [CoachChatException].
  @visibleForTesting
  Future<void> debugFencedRequest(Map<String, Object?> Function() body) =>
      _fencedRequest<void>(
        deadline: _planFrist,
        locale: _localeCode,
        body: body,
        tags: _planTags,
        parse: (_, _) {},
        afterDeadline: (_, _, _, _) async {},
      );

  /// One buffered proposal request (/plan, /log), fenced to this account: the
  /// bearer is captured before the call, the identity is re-checked after
  /// every await (A -> B -> A included), the body may come as JSON or as an
  /// SSE `done`, and a deadline or a lost connection asks the transcript
  /// before reporting an error. [tags] name the diagnostics;
  /// [failureForStatus] maps non-2xx statuses, by default like every other
  /// Coach request.
  Future<T> _fencedRequest<T>({
    required Duration deadline,
    required String locale,
    required Map<String, Object?> Function() body,
    required _RequestTags tags,
    required T Function(Map<dynamic, dynamic> payload, DateTime startedAt) parse,
    required Future<T> Function(
      DateTime startedAt,
      String authorization,
      void Function() verifyIdentity,
      bool connectionLost,
    )
    afterDeadline,
    Exception Function(int status, dynamic details)? failureForStatus,
  }) async {
    final startedAt = clock.now();
    final identity = _RequestIdentity(_client);
    String? authorization;
    void verifyIdentity() {
      if (!identity.isCurrent) {
        throw CoachChatException(_l10n.coachErrorSessionExpired);
      }
    }
    try {
      // Built inside the fence: a body that fails to build (a training
      // context, the local day) ends as a mapped error like any other.
      final payload = body();
      authorization = await _capturedAuthorization();
      verifyIdentity();
      final result = await _mitFrist(deadline, (abort) async {
        final res = await _client.functions.invoke(
          'coach-chat',
          headers: {
            'Authorization': authorization!,
            'Accept-Language': _requestLocale(locale),
          },
          body: payload,
          abortSignal: abort,
        );
        verifyIdentity();
        final data = res.data;
        if (data is Stream<List<int>>) {
          // The deadline also covers the body, not just response headers.
          final stream = await _sseLesen(data, null);
          verifyIdentity();
          final done = stream.done;
          if (done == null) {
            throw CoachChatException(_unreachableMessage);
          }
          return parse(done, startedAt);
        }
        return parse(data is Map ? data : const <dynamic, dynamic>{}, startedAt);
      });
      verifyIdentity();
      return result;
    } on CoachQuotaExceeded {
      verifyIdentity();
      rethrow;
    } on CoachChatException {
      verifyIdentity();
      rethrow;
    } on TimeoutException catch (e, stack) {
      verifyIdentity();
      _logSendFailure(e, stack);
      if (authorization == null) {
        throw CoachChatException(_l10n.coachErrorTimeout);
      }
      return await afterDeadline(
        startedAt, authorization, verifyIdentity, false,
      );
    } on RequestAbortedException catch (e, stack) {
      verifyIdentity();
      _logSendFailure(e, stack);
      if (authorization == null) {
        throw CoachChatException(_l10n.coachErrorTimeout);
      }
      return await afterDeadline(
        startedAt, authorization, verifyIdentity, false,
      );
    } on AuthRetryableFetchException catch (e) {
      // Refreshing the expired bearer failed for lack of a connection (or a
      // GoTrue 5xx), not because the session ended; nothing was sent. "Sign
      // in again" would be wrong advice to someone who is merely offline.
      throw CoachChatException(
        e.statusCode == null
            ? _l10n.coachErrorNoConnection
            : _unreachableMessage,
      );
    } on AuthException {
      throw CoachChatException(_l10n.coachErrorSessionExpired);
    } on FunctionsHttpException catch (e, stack) {
      verifyIdentity();
      _logSendFailure(e, stack);
      if (_statusIstVorfall(e.status)) _melde(tags.http, e, stack);
      throw (failureForStatus ?? _failureForStatus)(e.status, e.details);
    } on FunctionsRelayException catch (e, stack) {
      verifyIdentity();
      _logSendFailure(e, stack);
      _melde(tags.relay, e, stack);
      throw CoachChatException(_unreachableMessage);
    } on FunctionsFetchException catch (e, stack) {
      // A lost connection may have reached the server; see [_nachzuegler].
      verifyIdentity();
      _logSendFailure(e, stack);
      if (authorization == null) {
        throw CoachChatException(_l10n.coachErrorNoConnection);
      }
      return await afterDeadline(startedAt, authorization, verifyIdentity, true);
    } on http.ClientException catch (e, stack) {
      verifyIdentity();
      _logSendFailure(e, stack);
      if (authorization == null) {
        throw CoachChatException(_l10n.coachErrorNoConnection);
      }
      return await afterDeadline(startedAt, authorization, verifyIdentity, true);
    } catch (e, stack) {
      verifyIdentity();
      _logSendFailure(e, stack);
      _melde(tags.unknown, e, stack);
      throw CoachChatException(_unreachableMessage);
    } finally {
      unawaited(identity.dispose());
    }
  }

  /// Capture the bearer before the SDK can await a different account's token.
  /// Like userRpc, an anonymous call stays anonymous across a later login.
  Future<String> _capturedAuthorization() async {
    var session = _client.auth.currentSession;
    if (session != null && session.user.id != _userId) {
      throw const AuthException('Session changed');
    }
    if (session != null && session.isExpired) {
      await _client.auth.refreshSession();
      session = _client.auth.currentSession;
    }
    if (session != null && session.user.id != _userId) {
      throw const AuthException('Session changed');
    }
    return 'Bearer ${session?.accessToken ?? ''}';
  }

  CoachPlanReply _planFromPayload(
    Map<dynamic, dynamic> payload,
    String sessionId,
    DateTime startedAt, {
    bool discussion = false,
  }) {
    final reply = payload['reply'] is String
        ? (payload['reply'] as String).trim()
        : '';
    final refusal = payload['refusal'] == true;
    final rawPlan = payload['training_plan'];
    final returnedSession = payload['session_id'];
    final proposal = !refusal && rawPlan is Map
        ? CoachTrainingProposal.fromJson(rawPlan)
        : null;
    if (reply.isEmpty ||
        (payload['refusal'] != null && payload['refusal'] is! bool) ||
        (!refusal && !discussion && proposal == null) ||
        (discussion && (rawPlan != null || payload['recipe'] != null)) ||
        (rawPlan != null && payload['recipe'] != null) ||
        !_validReturnedSession(returnedSession)) {
      final error = CoachChatException(_l10n.coachErrorEmptyReply);
      _melde('coach.plan.invalidResponse', error, StackTrace.current);
      throw error;
    }
    final dailyLimit = _planCount(payload['daily_limit'], minimum: 1);
    _tageslimitMerken(dailyLimit, startedAt: startedAt);
    return CoachPlanReply(
      reply: reply,
      refusal: refusal,
      refusalReason: payload['refusal_reason'] is String
          ? payload['refusal_reason'] as String
          : null,
      proposal: proposal,
      remaining: _planCount(payload['remaining']),
      dailyLimit: dailyLimit,
      // ensureSession can select this account's default after remote deletion.
      // The request identity guard establishes the account, not ID equality.
      sessionId: returnedSession is String ? returnedSession : sessionId,
      assistantMessageId: _assistantMessageId(payload),
    );
  }

  /// [_planFromPayload]'s twin for /log: a refusal never carries a draft, a
  /// non-refusal needs a valid one, and no other proposal may ride along.
  /// Violations are reported by a fixed tag only, never with workout text.
  CoachWorkoutLogReply _workoutLogFromPayload(
    Map<dynamic, dynamic> payload,
    String sessionId,
    DateTime startedAt,
  ) {
    final reply = payload['reply'] is String
        ? (payload['reply'] as String).trim()
        : '';
    final refusal = payload['refusal'] == true;
    final rawLog = payload['workout_log'];
    final returnedSession = payload['session_id'];
    final proposal = !refusal && rawLog is Map
        ? CoachWorkoutLog.fromJson(rawLog)
        : null;
    if (reply.isEmpty ||
        (payload['refusal'] != null && payload['refusal'] is! bool) ||
        (!refusal && proposal == null) ||
        payload['training_plan'] != null ||
        payload['recipe'] != null ||
        !_validReturnedSession(returnedSession)) {
      final error = CoachChatException(_l10n.coachErrorEmptyReply);
      _melde('coach.workoutLog.invalidResponse', error, StackTrace.current);
      throw error;
    }
    // A prefilter refusal claims no slot and names neither count.
    final dailyLimit = _planCount(payload['daily_limit'], minimum: 1);
    _tageslimitMerken(dailyLimit, startedAt: startedAt);
    return CoachWorkoutLogReply(
      reply: reply,
      refusal: refusal,
      refusalReason: payload['refusal_reason'] is String
          ? payload['refusal_reason'] as String
          : null,
      proposal: proposal,
      remaining: _planCount(payload['remaining']),
      dailyLimit: dailyLimit,
      sessionId: returnedSession is String ? returnedSession : sessionId,
      assistantMessageId: _assistantMessageId(payload),
    );
  }

  /// The statuses with which a server answers a /log it cannot take: one that
  /// predates log mode (a rolled-back function knows no `local_date` and
  /// says `invalid_body`), or a request outside the contract. All of them
  /// end before session and quota work; no retry can change them.
  static const Set<String> _workoutLogUnsupported = {
    'invalid_body',
    'invalid_mode',
    'log_mode_required',
    'log_fields_not_supported',
  };

  Exception _workoutLogFailure(int status, dynamic details) {
    final error = details is Map ? details['error'] : null;
    // The device's day is more than a day off the server's: a wrong clock,
    // not an old version. No retry helps until the date is fixed.
    if (status == 400 && error == 'invalid_local_date') {
      return CoachRequestUnsupported(_l10n.coachWorkoutLogCheckDeviceDate);
    }
    if (status == 400 && _workoutLogUnsupported.contains(error)) {
      return CoachRequestUnsupported(_l10n.coachWorkoutLogUnavailable);
    }
    return _failureForStatus(status, details);
  }

  static final RegExp _returnedSessionPattern = RegExp(
    r'^[A-Za-z0-9_-]{1,100}$',
  );
  static final RegExp _assistantMessageIdPattern = RegExp(
    r'^[A-Za-z0-9_-]{1,94}$',
  );

  static bool _validReturnedSession(Object? value) =>
      value == null ||
      (value is String && _returnedSessionPattern.hasMatch(value));

  static String? _assistantMessageId(Map<dynamic, dynamic> payload) {
    final id = payload['assistant_message_id'];
    return id is String && _assistantMessageIdPattern.hasMatch(id) ? id : null;
  }

  static int? _planCount(Object? value, {int minimum = 0}) {
    if (value is! num ||
        !value.isFinite ||
        value < minimum ||
        value > 1000000 ||
        value != value.truncateToDouble()) {
      return null;
    }
    return value.toInt();
  }

  /// The persisted answer to [wish] after a deadline or a lost connection,
  /// read with the bearer captured for the request; null when the transcript
  /// cannot prove one.
  Future<ChatMessage?> _answerAfterDeadline(
    String sessionId,
    String wish,
    DateTime startedAt,
    String authorization,
    void Function() verifyIdentity,
    bool connectionLost,
    Duration deadline,
  ) async {
    verifyIdentity();
    final message = await _nachzuegler(
      sessionId: sessionId,
      gesendet: wish,
      begonnen: startedAt,
      frist: deadline,
      pruefen: verifyIdentity,
      historyLoader: () => _readHistory(
        sessionId,
        limit: 2,
        authorization: authorization,
        retry: !connectionLost,
      ),
    );
    verifyIdentity();
    return message;
  }

  Future<CoachPlanReply> _planAfterDeadline(
    String sessionId,
    String wish,
    DateTime startedAt,
    String authorization,
    void Function() verifyIdentity,
    bool connectionLost, {
    bool discussion = false,
  }) async {
    final message = await _answerAfterDeadline(
      sessionId, wish, startedAt, authorization, verifyIdentity,
      connectionLost, _planFrist,
    );
    final proposal = message?.trainingPlanProposal;
    if (message == null ||
        (!discussion && proposal == null && !message.refusal) ||
        (discussion && (proposal != null || message.recipeProposal != null))) {
      throw CoachChatException(_unbewiesen(connectionLost));
    }
    return CoachPlanReply(
      reply: message.content,
      refusal: message.refusal,
      proposal: proposal,
      sessionId: sessionId,
      assistantMessageId: message.id.isEmpty ? null : message.id,
    );
  }

  /// A row that is neither a refusal nor a log draft is no answer to /log,
  /// so the error stands. Quota stays unknown, as for every straggler.
  Future<CoachWorkoutLogReply> _workoutLogAfterDeadline(
    String sessionId,
    String wish,
    DateTime startedAt,
    String authorization,
    void Function() verifyIdentity,
    bool connectionLost,
  ) async {
    final message = await _answerAfterDeadline(
      sessionId, wish, startedAt, authorization, verifyIdentity,
      connectionLost, _logFrist,
    );
    final proposal = message?.workoutLogProposal;
    if (message == null || (proposal == null && !message.refusal)) {
      throw CoachChatException(_unbewiesen(connectionLost));
    }
    return CoachWorkoutLogReply(
      reply: message.content,
      refusal: message.refusal,
      proposal: proposal,
      sessionId: sessionId,
      assistantMessageId: message.id.isEmpty ? null : message.id,
    );
  }

  String get _unreachableMessage => _l10n.coachErrorUnreachable;

  void _logSendFailure(Object error, StackTrace stack) {
    dev.log(
      'CoachChatService.send failed',
      error: error,
      stackTrace: stack,
      name: 'eatova.coach',
    );
  }

  /// Maps an edge-function error status to the exception the coach screen
  /// understands. Raw server data never reaches the message: only a line
  /// cleared by [_serverReply], or a fixed text.
  Exception _failureForStatus(int status, dynamic details) {
    // `details` is dynamic — JSON from our function, but plain text or an HTML
    // page from the gateway. Anything but a Map becomes an empty Map so none
    // of the lookups below throw.
    final map = details is Map ? details : const <dynamic, dynamic>{};
    final serverReply = _serverReply(map);

    // 401/403: the session is gone — prompt a re-login instead of "unknown
    // error"; the function sends no displayable text here anyway.
    if (status == 401 || status == 403) {
      return CoachChatException(_l10n.coachErrorSessionExpired);
    }

    // Provider capacity is independent of the user's question quota. Never
    // lock the composer or claim that the user sent too many requests here.
    if (status == 429 && map['error'] == 'ai_budget_exhausted') {
      // The shared Free pool names when it opens again; no upgrade offer.
      final freeReset = freePoolResetOf(map);
      return CoachChatException(
        freeReset == null
            ? _unreachableMessage
            : _l10n.planFreePoolExhausted(
                coachQuotaClockLabel(_l10n.localeName, freeReset),
              ),
      );
    }
    if (status == 408 && map['error'] == 'request_timeout') {
      return CoachChatException(_l10n.coachErrorTimeout);
    }
    if ((status == 499 && map['error'] == 'request_aborted') ||
        (status == 400 && map['error'] == 'request_body_unavailable')) {
      return CoachChatException(_l10n.coachErrorRequestFailed);
    }

    if (status == 429) {
      // Own texts only: the function localizes these from Accept-Language,
      // and a gateway or an older deployment may answer in the other
      // language (spec §9).
      // Only quota_exceeded is the daily limit. `rate_limited` (burst brake)
      // carries no daily_limit and must not lock the composer for the day.
      if (map['error'] == 'quota_exceeded') {
        // The tier quota a Premium-aware function names (docs/PREMIUM.md
        // 3.1); an older deployment sends none and keeps today's handling.
        final hit = PlanLimitHit.fromBody(map);
        final planLimit = hit?.feature == PlanFeature.coach ? hit : null;
        final raw = map['daily_limit'];
        final limit = raw is num ? raw.toInt() : planLimit?.limit;
        // A 429 from a previous quota day cannot replace today's limit.
        if (planLimit == null || planLimit.resetAt.isAfter(clock.now())) {
          _tageslimitMerken(limit);
        }
        return CoachQuotaExceeded(
          message: limit != null
              ? _l10n.coachErrorDailyLimitReached(
                  limit,
                  coachQuotaResetLabel(_l10n.localeName),
                )
              : _l10n.coachErrorQuotaFallback(
                  coachQuotaResetLabel(_l10n.localeName),
                ),
          // The function's 429 always carries daily_limit; if a gateway body
          // omits it, fall back to the shared display constant.
          dailyLimit: limit ?? ChatQuotaSnapshot.standardTageslimit,
          limitNamed: limit != null,
          planLimit: planLimit,
        );
      }
      return CoachChatException(_l10n.coachErrorTooManyRequests);
    }

    if (status == 413) {
      return CoachChatException(
        serverReply ?? _l10n.coachErrorImageTooLarge,
      );
    }

    if (status >= 500) {
      // 5xx bodies are internals ("rpc_unavailable", gateway HTML) — never
      // display them, even if a reply field is present.
      return CoachChatException(_unreachableMessage);
    }

    return CoachChatException(
      serverReply ?? _l10n.coachErrorRequestFailed,
    );
  }

  /// Clears the server-authored display text, or null if it does not look like
  /// a finished message. Deliberately strict: `details` may be an HTML error
  /// page, a stack trace or a JSON fragment, and a generic fallback beats a
  /// raw dump on screen.
  static String? _serverReply(Map<dynamic, dynamic> details) {
    final raw = details['reply'];
    if (raw is! String) return null;
    final text = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty || text.length > 240) return null;
    // Reject markup and dump fragments.
    if (RegExp(r'[<>{}]').hasMatch(text)) return null;
    return text;
  }
}

// ---------------------------------------------------------------------------
// B7 — reading the coach-chat SSE stream
//
// Wire shape (supabase/functions/coach-chat/handler.ts, `sseFrame`):
//   event: meta   data: {"session_id":…,"remaining":<omitted if unknown>,…}
//   event: delta  data: {"t":"<chunk>"}
//   event: done   data: <the exact object the buffered path returns>
//   event: error  data: {"error":"provider_error"|"provider_timeout"}
// `done` and `error` are mutually exclusive and always last.
// ---------------------------------------------------------------------------

/// Tracks account changes throughout one request, including A -> B -> A.
/// Token refresh for the same account remains valid; a new login does not.
class _RequestIdentity {
  _RequestIdentity(this._client)
      : _initialSession = _client.auth.currentSession,
        _userId = _client.auth.currentUser?.id {
    // The sync stream: the async one replays its latest event to every new
    // subscriber, an error included (a failed refresh, a bad callback link),
    // and that error blocked every request until the next data event.
    // Identity changes always arrive as data events.
    // ignore: invalid_use_of_internal_member
    _subscription = _client.auth.onAuthStateChangeSync.listen((state) {
      if (state.session?.user.id != _userId ||
          (state.event == AuthChangeEvent.signedIn &&
              !identical(state.session, _initialSession) &&
              identical(state.session, _client.auth.currentSession))) {
        _changed = true;
      }
    }, onError: (Object _, StackTrace __) {});
  }

  final SupabaseClient _client;
  final Session? _initialSession;
  final String? _userId;
  late final StreamSubscription<AuthState> _subscription;
  bool _changed = false;
  bool _active = true;

  bool get isCurrent =>
      _active && !_changed && _client.auth.currentUser?.id == _userId;

  Future<void> dispose() {
    _active = false;
    return _subscription.cancel();
  }
}

/// Diagnostic tags of one fenced request; source literals only, since they
/// become Sentry `context` tags.
class _RequestTags {
  const _RequestTags({
    required this.http,
    required this.relay,
    required this.unknown,
  });

  final String http;
  final String relay;
  final String unknown;
}

/// What one finished `coach-chat` SSE response amounted to.
class _SseAntwort {
  const _SseAntwort({
    required this.text,
    required this.meta,
    this.done,
    this.fehler,
  });

  /// The `delta` texts concatenated — a live PREVIEW, never the final answer.
  /// Legitimately empty: a refusal and a prompt-leak hit send `meta` then
  /// `done` and not a single delta.
  final String text;

  /// The `meta` payload, empty until the event arrived.
  final Map<dynamic, dynamic> meta;

  /// The `done` payload — identical to the buffered body, and authoritative.
  final Map<dynamic, dynamic>? done;

  /// The `error` code, if the stream ended on one instead of on `done`.
  final String? fehler;
}

/// Parses the SSE frames of [bytes], handing every intermediate state to
/// [onPartialReply].
///
/// Deliberately forgiving in both directions. A frame whose payload is not
/// JSON, an unknown event name, a keep-alive comment and a body cut mid-frame
/// are all skipped rather than thrown: this runs after a 200 with an answer
/// already on the way, and killing it would cost the whole reply plus the
/// daily slot that paid for it. What it does NOT do is invent — a stream that
/// carried no usable frame comes back empty and the caller decides.
Future<_SseAntwort> _sseLesen(
  Stream<List<int>> bytes,
  void Function(String text)? onPartialReply,
) async {
  final text = StringBuffer();
  final daten = StringBuffer();
  var ereignis = '';
  var rest = '';
  Map<dynamic, dynamic> meta = const <dynamic, dynamic>{};
  Map<dynamic, dynamic>? done;
  String? fehler;

  void rahmenAbschliessen() {
    final roh = daten.toString();
    final name = ereignis;
    daten.clear();
    ereignis = '';
    if (roh.isEmpty) return;
    final Object? nutzlast;
    try {
      nutzlast = jsonDecode(roh);
    } on FormatException {
      // A frame that is not JSON is a hiccup on the way, not a reason to drop
      // an answer that is still arriving: it costs at most one preview chunk.
      return;
    }
    if (nutzlast is! Map) return;
    switch (name) {
      case 'meta':
        meta = nutzlast;
      case 'delta':
        final stueck = nutzlast['t'];
        if (stueck is! String || stueck.isEmpty) return;
        text.write(stueck);
        onPartialReply?.call(text.toString());
      case 'done':
        done = nutzlast;
      case 'error':
        final code = nutzlast['error'];
        fehler = code is String ? code : 'provider_error';
    }
  }

  void zeile(String roh) {
    final line = roh.endsWith('\r') ? roh.substring(0, roh.length - 1) : roh;
    // Blank = end of frame, ":" = keep-alive comment, no colon at all = a
    // field without a value, which carries nothing either way.
    if (line.isEmpty) return rahmenAbschliessen();
    if (line.startsWith(':')) return;
    final trenner = line.indexOf(':');
    if (trenner < 0) return;
    final feld = line.substring(0, trenner);
    var wert = line.substring(trenner + 1);
    if (wert.startsWith(' ')) wert = wert.substring(1);
    if (feld == 'event') ereignis = wert;
    if (feld == 'data') {
      if (daten.isNotEmpty) daten.write('\n');
      daten.write(wert);
    }
  }

  // `allowMalformed`: a connection cut inside a multi-byte character must not
  // become a FormatException that loses the answer around it.
  await for (final stueck
      in bytes.transform(const Utf8Decoder(allowMalformed: true))) {
    rest += stueck;
    for (;;) {
      final schnitt = rest.indexOf('\n');
      if (schnitt < 0) break;
      zeile(rest.substring(0, schnitt));
      rest = rest.substring(schnitt + 1);
    }
  }
  // A body that ended without its closing blank line still gets its last frame
  // decided: half a payload cannot parse and falls away, a whole one is the
  // `done` the whole answer hangs on.
  if (rest.isNotEmpty) zeile(rest);
  rahmenAbschliessen();

  return _SseAntwort(
    text: text.toString(),
    meta: meta,
    done: done,
    fehler: fehler,
  );
}

class CoachChatReply {
  const CoachChatReply({
    required this.reply,
    required this.refusal,
    required this.sessionId,
    this.refusalReason,
    this.remaining,
    this.dailyLimit,
  });

  final String reply;
  final bool refusal;
  final String sessionId;
  final String? refusalReason;
  final int? remaining;

  /// The daily limit as the server names it (the plan's `coach_daily`, sent
  /// as `daily_limit`); without it the screen would count against its
  /// assumed default and show an invented number. null only on older
  /// function deployments.
  final int? dailyLimit;
}

/// Recipe-mode response. On [refusal], [proposal] is null and [reply] holds
/// the refusal sentence; otherwise [proposal] carries the recipe (possibly
/// with an image) and [reply] the summary that also lands in the history.
class CoachRecipeReply {
  const CoachRecipeReply({
    required this.reply,
    required this.refusal,
    required this.sessionId,
    this.proposal,
    this.remaining,
    this.dailyLimit,
    this.assistantMessageId,
    this.imageLocked = false,
  });

  final String reply;
  final bool refusal;
  final String sessionId;
  final CoachRecipeProposal? proposal;
  final int? remaining;
  final int? dailyLimit;

  /// Id of the persisted assistant row, the key of the local image store so
  /// the card survives a reload. null on older function deployments, where the
  /// card is ephemeral.
  final String? assistantMessageId;

  /// The plan has no AI picture (`image_locked`): the recipe came without
  /// one on purpose, and the card says Premium has it.
  final bool imageLocked;
}

/// Training-plan result. Refusals never carry an adoptable proposal.
class CoachPlanReply {
  const CoachPlanReply({
    required this.reply,
    required this.refusal,
    required this.sessionId,
    this.proposal,
    this.refusalReason,
    this.remaining,
    this.dailyLimit,
    this.assistantMessageId,
  });

  final String reply;
  final bool refusal;
  final String sessionId;
  final CoachTrainingProposal? proposal;
  final String? refusalReason;
  final int? remaining;
  final int? dailyLimit;
  final String? assistantMessageId;
}

/// Workout-log result. Refusals never carry an addable draft; a missing
/// [assistantMessageId] means the server could not store the answer.
class CoachWorkoutLogReply {
  const CoachWorkoutLogReply({
    required this.reply,
    required this.refusal,
    required this.sessionId,
    this.proposal,
    this.refusalReason,
    this.remaining,
    this.dailyLimit,
    this.assistantMessageId,
  });

  final String reply;
  final bool refusal;
  final String sessionId;
  final CoachWorkoutLog? proposal;
  final String? refusalReason;
  final int? remaining;
  final int? dailyLimit;
  final String? assistantMessageId;
}

/// Holds a Coach request open after a lost connection while the server may
/// still store its answer (COACH-4). Installed by the screen as
/// [CoachChatService.answerWaiter].
abstract interface class CoachAnswerWaiter {
  /// Waits about [interval] before the next transcript check of a request in
  /// [sessionId]; false stops waiting and lets the error stand.
  Future<bool> pause(String sessionId, Duration interval);
}

/// Where one account keeps its last known Coach quota between app starts
/// (2026-10-22): the encrypted account cache, cleared with it on sign-out and
/// account deletion. Installed by the account's store as
/// [CoachChatService.quotaMemory]; records are plain JSON maps.
abstract interface class CoachQuotaMemory {
  Future<Map<String, dynamic>?> readCoachQuota();
  Future<void> writeCoachQuota(Map<String, dynamic> record);
}

/// One transcript check of [CoachChatService._nachzuegler].
class _Transkriptbefund {
  const _Transkriptbefund.beantwortet(ChatMessage this.antwort)
      : frageOffen = false,
        unbekannt = false;
  const _Transkriptbefund.offen()
      : antwort = null,
        frageOffen = true,
        unbekannt = false;
  const _Transkriptbefund.unbekannt()
      : antwort = null,
        frageOffen = false,
        unbekannt = true;
  const _Transkriptbefund.keiner()
      : antwort = null,
        frageOffen = false,
        unbekannt = false;

  final ChatMessage? antwort;

  /// The question is the last row, without an answer yet.
  final bool frageOffen;

  /// The lookup failed.
  final bool unbekannt;
}

class CoachChatException implements Exception {
  const CoachChatException(this.message);
  final String message;
  @override
  String toString() => 'CoachChatException: $message';
}

/// A request this server cannot take (a `/log` on a function that predates
/// it). Certain, so no retry is offered; nothing was charged.
class CoachRequestUnsupported extends CoachChatException {
  const CoachRequestUnsupported(super.message);
}

/// "Unknown": the server delivered no reliable state (offline, expired token,
/// broken RPC, answer without numbers).
///
/// An exception rather than a sentinel value, because a placeholder object
/// looks like a real server answer to the caller — that is how the quota lock
/// broke. Whoever catches this keeps their last known state instead of
/// replacing it with a guess. Carries no display text: this is missing
/// information, not an error the user must read.
class CoachDataUnavailable implements Exception {
  const CoachDataUnavailable(this.reason, [this.cause]);

  final String reason;
  final Object? cause;

  @override
  String toString() => 'CoachDataUnavailable: $reason';
}

class CoachQuotaExceeded implements Exception {
  const CoachQuotaExceeded({
    required this.message,
    required this.dailyLimit,
    this.limitNamed = true,
    this.planLimit,
  });

  /// The text of a deployment without [planLimit]; with one the screen
  /// builds the notice from the plan.
  final String message;
  final int dailyLimit;

  /// False when the body named no limit and [dailyLimit] is the fallback.
  final bool limitNamed;

  /// The tier quota that is used up; null from an older deployment.
  final PlanLimitHit? planLimit;
}
