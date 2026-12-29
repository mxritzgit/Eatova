import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_repository.dart';
import '../l10n/l10n.dart';
import '../services/local_cache.dart'
    show KeyValueStore, SharedPreferencesStore;
import '../services/secure_screen.dart';
import '../theme/app_icons.dart';
import '../theme/app_tokens.dart';
import '../widgets/auth/auth_controls.dart';
import '../widgets/common/motion.dart';
import '../widgets/shared/eatova_wordmark.dart';
import '../widgets/design/controls.dart';
import '../widgets/design/sheets.dart' show finishOwnRoute;
import 'settings/account_change_messages.dart'
    show
        AuthErrorBefund,
        AuthErrorKind,
        classifyAuthError,
        isPlausibleAccountEmail,
        kAccountCodeLength,
        kAccountMinPasswordLength;

/// Which code flow is running: password reset or signup confirmation.
enum AuthCodeFlow { recovery, signup }

typedef AuthCodeResult = ({AuthCodeFlow flow, String email});

/// Above this many seconds the wait is spoken in minutes — a quota block of a
/// few minutes would otherwise read "in 180 s".
const int _minutenSchwelleSekunden = 120;

/// Guard state for ONE address.
class _ThrottleState {
  const _ThrottleState({
    this.lastSent,
    this.failedAttempts = 0,
    this.cooldown = _OtpSendThrottle.cooldown,
    this.bypassUsed = false,
    this.estimated = false,
  });

  final DateTime? lastSent;
  final int failedAttempts;

  /// The running lock is this app's own ESTIMATE of the project-wide mail
  /// quota ([_OtpSendThrottle.quotaCooldown]) rather than a wait the server
  /// named. Only such a lock gets the "try anyway" escape. Explicit instead of
  /// inferred from the duration: a server-named wait can be any length, and
  /// the estimate must stay an estimate even when the server's number happens
  /// to equal it (review 2026-09-01). Entries an older build persisted carry
  /// no flag and get no escape — their wait is clamped on read anyway.
  final bool estimated;

  /// How long [lastSent] blocks the next send. Variable since P4-03: the
  /// server's own wait wins when it is longer, and the mail quota blocks for
  /// [_OtpSendThrottle.quotaCooldown] instead of a minute.
  final Duration cooldown;

  /// The "try anyway" escape out of the quota block was already spent for this
  /// lock (P4-03b). Persisted with the rest, or leaving and reopening the page
  /// would hand out a fresh escape every time.
  ///
  /// It is bound to the ADDRESS like everything else here, and
  /// `rate_limit_email_sent` is NOT: that quota is PROJECT-wide. So typing a
  /// second address does yield a second escape against the same server bucket.
  /// That is a known property of the address binding, not something this flag
  /// closes — a guard keyed on one address cannot see a project-wide bucket,
  /// and the class comment on [_OtpSendThrottle] says why that is acceptable:
  /// this is a benign-case brake, the real limit is the server's (see
  /// supabase/AUTH_EMAIL_OTP.md).
  final bool bypassUsed;
}

/// Persistent, ADDRESS-bound guard for sending codes (audit 2026-08-14).
///
/// `sendPasswordReset` mails any typed address, so a guard living only on the
/// screen instance is none: leaving and reopening the page would reset it and
/// let a stranger's inbox be flooded while the GoTrue hourly quota drains.
/// The timestamp therefore goes to device storage, keyed by the address.
///
/// The key holds an FNV-1a digest of the normalized address, not its plaintext,
/// so prefs keep no list of typed (possibly foreign) addresses. The digest only
/// needs to be stable and collision-poor, not cryptographic.
///
/// Storage carries the guard's DURABILITY, it is not its precondition: if it
/// does not answer, sending still proceeds — the state is read ahead (while
/// typing) and written alongside, never awaited on the send path. Awaiting it
/// once made the button fail-closed and could block every mail.
///
/// Deliberately FAIL-OPEN and purely CLIENT-SIDE: another client (curl, a
/// second device, a patched app) bypasses it trivially, [maxAttempts]
/// included. It is a cost and abuse brake for the benign case, NOT brute-force
/// protection — that must come from the server (see
/// supabase/AUTH_EMAIL_OTP.md).
class _OtpSendThrottle {
  _OtpSendThrottle(this._injected);

  /// Floor for every lock, and the wait after a successful send. A shorter
  /// value named by the server does not lower it: the brake is ours.
  static const Duration cooldown = Duration(seconds: 60);

  /// Lock after GoTrue's mail quota (`rate_limit_email_sent`) is spent.
  ///
  /// That quota is PROJECT-wide (one bucket for every user, not per account)
  /// and a TOKEN BUCKET: 60 per hour since 2026-09-01
  /// (supabase/AUTH_EMAIL_OTP.md), so the FIRST token is back after ~60 s —
  /// but every other user competes for it and the server never says when.
  /// Three minutes is the conservative guess; the escape link
  /// ([_AuthCodeScreenState._resend] with `trotzdem: true`) covers the rest.
  /// The former 30 minutes were the maths for the 2/h misconfiguration (burst
  /// 2, refill 2/h → first token after ~1800 s, P4-03b); entries an older
  /// build persisted with that value are clamped on read. Verifying a code
  /// that already arrived stays possible the whole time.
  static const Duration quotaCooldown = Duration(minutes: 3);

  static const int maxAttempts = 5;
  static const String storagePrefix = 'eatova.v1.otp_guard.';

  final KeyValueStore? _injected;

  /// The single in-flight resolution; without it every read and write would
  /// start another `SharedPreferences.getInstance()`.
  Future<KeyValueStore?>? _resolving;

  Future<KeyValueStore?> _store() {
    final injiziert = _injected;
    if (injiziert != null) return Future<KeyValueStore?>.value(injiziert);
    return _resolving ??= _resolve();
  }

  Future<KeyValueStore?> _resolve() async {
    try {
      return await SharedPreferencesStore.create();
    } catch (_) {
      // Prefs unavailable: see class comment (fail-open).
      return null;
    }
  }

  static String _key(String email) {
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode(email.trim().toLowerCase())) {
      hash = (hash ^ byte) & 0xFFFFFFFF;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return '$storagePrefix${hash.toRadixString(16)}';
  }

  Future<_ThrottleState> read(String email) async {
    final store = await _store();
    if (store == null) return const _ThrottleState();
    final key = _key(email);
    try {
      final roh = await store.getString(key);
      if (roh == null) return const _ThrottleState();
      final map = jsonDecode(roh) as Map<String, dynamic>;
      final gesendet = map['sent'];
      final fehl = map['failed'];
      final warte = map['wait'];
      final stand = _ThrottleState(
        lastSent: gesendet is int
            ? DateTime.fromMillisecondsSinceEpoch(gesendet)
            : null,
        failedAttempts: fehl is int && fehl > 0 ? fehl : 0,
        // Clamped to [quotaCooldown]: an entry written by an older build has
        // no 'wait' at all, and a broken (or tampered) one must not be able to
        // block sending for days.
        cooldown: warte is int && warte > 0
            ? Duration(seconds: warte.clamp(1, quotaCooldown.inSeconds))
            : cooldown,
        bypassUsed: map['bypass'] == true,
        estimated: map['guess'] == true,
      );
      // Clean up on read (W3c): `otp_guard.<hash>` keys would otherwise pile
      // up forever; no background job needed.
      if (_expired(stand)) {
        unawaited(store.remove(key));
        return const _ThrottleState();
      }
      return stand;
    } catch (_) {
      // A broken entry must not block the flow.
      return const _ThrottleState();
    }
  }

  /// `true` when [stand] no longer has any effect and may be evicted.
  ///
  /// An active lockout (>= [maxAttempts]) never expires on its own — it holds
  /// until a real new send ([_stamp] with `resetAttempts: true`) and must not
  /// be lifted silently by the cleanup.
  bool _expired(_ThrottleState stand) {
    if (stand.failedAttempts >= maxAttempts) return false;
    final start = stand.lastSent;
    if (start == null) return false;
    return clock.now().difference(start) >= stand.cooldown;
  }

  /// `true` when the state was actually persisted.
  Future<bool> write(String email, _ThrottleState state) async {
    final store = await _store();
    if (store == null) return false;
    try {
      await store.setString(
        _key(email),
        jsonEncode(<String, dynamic>{
          'sent': state.lastSent?.millisecondsSinceEpoch,
          'failed': state.failedAttempts,
          'wait': state.cooldown.inSeconds,
          'bypass': state.bypassUsed,
          'guess': state.estimated,
        }),
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Page for the 8-digit e-mail codes (OTP instead of mail link, length in
/// [kAccountCodeLength]). Codes are valid 10 minutes (mailer_otp_exp).
///
///  * [AuthCodeFlow.recovery]: request code -> isolated verification -> reset
///    password -> normal login. The send confirmation stays NEUTRAL:
///    it never reveals whether an account exists for the address.
///  * [AuthCodeFlow.signup]: confirm the fixed address, then normal login.
class AuthCodeScreen extends StatefulWidget {
  const AuthCodeScreen({
    super.key,
    required this.authRepository,
    required this.flow,
    this.initialEmail = '',
    this.throttleStore,
  });

  final AuthRepository authRepository;
  final AuthCodeFlow flow;
  final String initialEmail;

  /// Replaces SharedPreferences as the guard's storage — for tests that
  /// reproduce the cooldown without a plugin channel.
  final KeyValueStore? throttleStore;

  @override
  State<AuthCodeScreen> createState() => _AuthCodeScreenState();
}

/// Steps of the recovery flow; signup starts at the code.
enum _Step { email, code, password }

class _AuthCodeScreenState extends State<AuthCodeScreen> {
  late final TextEditingController _email =
      TextEditingController(text: widget.initialEmail);
  final TextEditingController _code = TextEditingController();
  final TextEditingController _password = TextEditingController();

  late _Step _step =
      widget.flow == AuthCodeFlow.signup ? _Step.code : _Step.email;
  bool _busy = false;
  bool _passwordVisible = false;
  PasswordRecovery? _recovery;
  String? _error;
  String Function(int)? _waitHint;
  bool _waitTicked = false;
  String? _message;

  late final _OtpSendThrottle _throttle =
      _OtpSendThrottle(widget.throttleStore);
  DateTime? _lastSent;
  int _failedAttempts = 0;
  int _cooldownSeconds = 0;

  /// How long [_lastSent] blocks — 60 s after a normal send, the server's own
  /// wait when it is longer, [_OtpSendThrottle.quotaCooldown] after the mail
  /// quota (P4-03).
  Duration _cooldownDauer = _OtpSendThrottle.cooldown;

  /// The escape out of the quota block is spent for the current lock (P4-03b).
  bool _bypassUsed = false;

  Timer? _ticker;

  /// Address [_lastSent] and [_failedAttempts] currently belong to, and the
  /// token that fences off late-arriving reads.
  String? _guardFor;

  /// `true` once this session stamped or counted for [_guardFor]; a read
  /// arriving afterwards is stale and must not roll the screen state back.
  bool _guardTouched = false;

  bool get _isRecovery => widget.flow == AuthCodeFlow.recovery;

  // A popped route stays mounted during its reverse animation; an in-flight
  // verification must not pop the newly signed-in home beneath it.
  bool get _ownsCurrentRoute => ModalRoute.of(context)?.isCurrent ?? false;

  /// Address the guard and the failure counter hang on. From the code step on
  /// the field is hidden, so the value is stable.
  String get _guardEmail => _email.text.trim();

  /// Storage and guard must mean the same address — same normalization as
  /// [_OtpSendThrottle._key].
  static String _normalisiert(String email) => email.trim().toLowerCase();

  bool get _locked => _failedAttempts >= _OtpSendThrottle.maxAttempts;

  /// True while the running lock is our own ESTIMATE of the mail quota rather
  /// than a wait the server named. Only then is "try anyway" honest — a
  /// server-named number is authoritative and needs no escape (P4-03b).
  /// Carried explicitly ([_ThrottleState.estimated]), not derived from the
  /// duration — see there.
  bool _sperreIstSchaetzung = false;

  /// The escape shows while a GUESSED lock runs — in both steps that can walk
  /// into one, under the same rule (P4-03b).
  bool get _auswegSichtbar => _cooldownSeconds > 0 && _sperreIstSchaetzung;

  AppLocalizations get _l10n => context.l10n;

  /// The escape out of a GUESSED lock, traded for a sentence once spent — a
  /// dimmed dead link would say less. [onTap] is the send belonging to the
  /// current step; the rule around it is identical either way.
  Widget _ausweg(
    AppLocalizations l10n,
    AppTokens t, {
    required VoidCallback onTap,
  }) {
    return Center(
      child: _bypassUsed
          ? Padding(
              key: const ValueKey('code-send-anyway-used'),
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                l10n.authCodeSendAnywayUsed,
                textAlign: TextAlign.center,
                style: AppType.ui(12, color: t.ink2, height: 1.4),
              ),
            )
          : AuthTextLink(
              linkKey: const ValueKey('code-send-anyway'),
              label: l10n.authCodeSendAnyway,
              emphasis: true,
              onTap: _busy ? null : onTap,
            ),
    );
  }

  @override
  void initState() {
    super.initState();
    _email.addListener(_onEmailChanged);
    unawaited(_hydrate(widget.initialEmail));
  }

  @override
  void dispose() {
    _ticker?.cancel();
    unawaited(_recovery?.close());
    _email.removeListener(_onEmailChanged);
    _email.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  /// Loads stamp and failure counter from storage, on page build and on every
  /// address change — that is how the guard survives navigation and restarts.
  ///
  /// Deliberately NOT on the send path: the tap must never wait for device
  /// storage (see [_OtpSendThrottle]). If the state is still pending, the
  /// guard simply does not apply — fail-open.
  Future<void> _hydrate(String email) async {
    final ziel = _normalisiert(email);
    if (ziel.isEmpty) return;
    _guardFor = ziel;
    final stand = await _throttle.read(ziel);
    // Different address by now — or the screen already knows better?
    if (!mounted || _guardFor != ziel || _guardTouched) return;
    setState(() {
      _lastSent = stand.lastSent;
      _failedAttempts = stand.failedAttempts;
      _cooldownDauer = stand.cooldown;
      _bypassUsed = stand.bypassUsed;
      _sperreIstSchaetzung = stand.estimated;
      _cooldownSeconds = _remainingSeconds();
    });
    _syncTicker();
  }

  /// The guard is bound to the ADDRESS, so a newly typed one starts fresh.
  /// Storage is read while typing, so the state is there before the tap.
  void _onEmailChanged() {
    final ziel = _normalisiert(_email.text);
    if (ziel == _guardFor) return;
    setState(() {
      _error = null;
      _waitHint = null;
      _guardFor = null;
      _guardTouched = false;
      _lastSent = null;
      _failedAttempts = 0;
      _cooldownDauer = _OtpSendThrottle.cooldown;
      _bypassUsed = false;
      _sperreIstSchaetzung = false;
      _cooldownSeconds = 0;
    });
    _syncTicker();
    unawaited(_hydrate(ziel));
  }

  int _remainingSeconds() {
    final start = _lastSent;
    if (start == null) return 0;
    final dauer = _cooldownDauer;
    final rest = dauer - clock.now().difference(start);
    // `isNegative` clamps the low end; the high end needs the same clamp: a
    // remainder above the cooldown itself means a rewound device clock, not a
    // longer cooldown. Without it the user is stuck in a persistent self-DoS
    // ("next code in 86400 s") (W3b).
    if (rest.isNegative || rest > dauer) return 0;
    return (rest.inMilliseconds / 1000).ceil();
  }

  /// Label of the resend link. Seconds up to [_minutenSchwelleSekunden],
  /// minutes above it — the hourly quota block would otherwise count down
  /// from "3600 s" (P4-03).
  String _countdownLabel(int sekunden) => sekunden > _minutenSchwelleSekunden
      ? _l10n.authCodeResendCountdownMinutes((sekunden / 60).ceil())
      : _l10n.authCodeResendCountdown(sekunden);

  /// Same split for the inline hint on a tap that came too early.
  String _wartehinweis(int sekunden) => sekunden > _minutenSchwelleSekunden
      ? _l10n.authCodeThrottleWaitMinutes((sekunden / 60).ceil())
      : _l10n.authCodeThrottleWait(sekunden);

  /// And for the server's own throttle answer.
  String _drosselHinweis(int sekunden) => sekunden > _minutenSchwelleSekunden
      ? _l10n.authCodeRateLimitedMinutes((sekunden / 60).ceil())
      : _l10n.authCodeRateLimitedSeconds(sekunden);

  // Keep the hint and link on the same clock, including the first frame
  // after resuming from the mail app.
  void _showWait(int seconds) {
    setState(() {
      _error = null;
      _message = null;
      _cooldownSeconds = seconds;
      _waitHint = _wartehinweis;
      _waitTicked = false;
    });
    _syncTicker();
  }

  void _syncTicker() {
    if (_cooldownSeconds <= 0) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _tick() {
    final rest = _remainingSeconds();
    // No rebuild without a visible change.
    if (rest == _cooldownSeconds) return;
    // Above the threshold only a changed MINUTE is visible; an hour-long quota
    // block would otherwise rebuild the page 3600 times to show the same text.
    // The value still has to advance, or the next tick compares against a
    // stale one.
    if (rest > _minutenSchwelleSekunden &&
        _cooldownSeconds > _minutenSchwelleSekunden &&
        (rest / 60).ceil() == (_cooldownSeconds / 60).ceil()) {
      _cooldownSeconds = rest;
      return;
    }
    setState(() {
      _cooldownSeconds = rest;
      _waitTicked = _waitHint != null;
      if (rest <= 0) _waitHint = null;
    });
    if (rest <= 0) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  /// Stamps a send. The guard applies IMMEDIATELY; persisting runs alongside
  /// and only makes it durable. [resetAttempts] is for real sends — a new code
  /// voids the old failed attempts. [cooldown] is how long the stamp blocks;
  /// it goes to storage too, so the block survives navigation and restarts.
  /// [estimated] marks a quota GUESS (the only lock with an escape).
  void _stamp(
    String email, {
    required bool resetAttempts,
    required Duration cooldown,
    bool bypassUsed = false,
    bool estimated = false,
  }) {
    final jetzt = clock.now();
    final versuche = resetAttempts ? 0 : _failedAttempts;
    _guardTouched = true;
    unawaited(_throttle.write(
      email,
      _ThrottleState(
        lastSent: jetzt,
        failedAttempts: versuche,
        cooldown: cooldown,
        bypassUsed: bypassUsed,
        estimated: estimated,
      ),
    ));
    if (!mounted) return;
    setState(() {
      _guardFor = _normalisiert(email);
      _lastSent = jetzt;
      _failedAttempts = versuche;
      _cooldownDauer = cooldown;
      _bypassUsed = bypassUsed;
      _sperreIstSchaetzung = estimated;
      _cooldownSeconds = _remainingSeconds();
    });
    _syncTicker();
  }

  /// Marks the escape out of the current lock as spent WITHOUT touching that
  /// lock: stamp, duration and failure counter stay exactly as they are, only
  /// [_ThrottleState.bypassUsed] flips (P4-03b, hole 1).
  ///
  /// Restamping instead would push the lock's end minutes into the future
  /// every time the escape hits a server error — punishing the user for the
  /// server's fault. The escape is a TRY, not a promise: it is spent because it
  /// went out, and the wait it was trying to skip is unchanged by that.
  void _markBypassUsed(String email) {
    if (_bypassUsed) return;
    _guardTouched = true;
    unawaited(_throttle.write(
      email,
      _ThrottleState(
        lastSent: _lastSent,
        failedAttempts: _failedAttempts,
        cooldown: _cooldownDauer,
        bypassUsed: true,
        estimated: _sperreIstSchaetzung,
      ),
    ));
    if (!mounted) return;
    setState(() => _bypassUsed = true);
  }

  /// Like [_stamp] without awaiting storage: the counter costs no mail, it
  /// only locks the input until a new code arrives.
  void _countFailedAttempt(String email) {
    final naechster = _failedAttempts + 1;
    _guardTouched = true;
    unawaited(_throttle.write(
      email,
      _ThrottleState(
        lastSent: _lastSent,
        failedAttempts: naechster,
        cooldown: _cooldownDauer,
        bypassUsed: _bypassUsed,
        estimated: _sperreIstSchaetzung,
      ),
    ));
    if (!mounted) return;
    setState(() => _failedAttempts = naechster);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _waitHint = null;
      _message = null;
    });
    try {
      await action();
    } catch (error) {
      if (!mounted || _waitHint != null) return;
      setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _friendlyError(Object error) {
    final befund = classifyAuthError(error);
    switch (befund.kind) {
      case AuthErrorKind.unavailable:
        return _l10n.authErrorUnavailable;
      case AuthErrorKind.offline:
        return _l10n.authCodeOfflineError;
      case AuthErrorKind.serverFault:
        // gotrue reports EVERY 5xx as AuthRetryableFetchException, the same
        // type a dead radio cell produces. Sent as "offline" it told the user
        // to check a connection that was demonstrably fine — the server had
        // answered.
        return _l10n.authErrorServerFault;
      case AuthErrorKind.sendThrottled:
      case AuthErrorKind.rateLimited:
        // Send limits already have a countdown from _sendGuarded. A limit
        // on verification or a password update says nothing about sending.
        return _l10n.settingsAccountRateLimited;
      case AuthErrorKind.quotaExhausted:
        return _l10n.authCodeQuotaExhausted;
      case AuthErrorKind.emailInvalid:
        // Reachable on the ADDRESS step: our own check is shape-only, GoTrue's
        // is stricter.
        return _l10n.authErrorInvalidEmail;
      case AuthErrorKind.passwordSameAsOld:
        return _l10n.settingsAccountPasswordSameAsOld;
      case AuthErrorKind.passwordWeak:
        return _l10n.settingsAccountPasswordWeak;
      case AuthErrorKind.codeRejected:
        return _l10n.authCodeErrorRejected;
      // Naming a taken address here would confirm account existence to whoever
      // typed it (house rule against enumeration), so it stays generic.
      case AuthErrorKind.emailTaken:
      case AuthErrorKind.currentPasswordRequired:
      case AuthErrorKind.currentPasswordInvalid:
      case AuthErrorKind.unknown:
        return _l10n.authErrorGeneric;
    }
  }

  /// How long a rejected send blocks the next one — `Duration.zero` when the
  /// error says nothing about sending.
  ///
  /// [_OtpSendThrottle.cooldown] stays the floor: a server wait BELOW it must
  /// not weaken our own abuse brake, and the message quotes exactly the value
  /// used here, so hint and countdown can never disagree.
  Duration _sperrDauer(AuthErrorBefund befund) {
    switch (befund.kind) {
      case AuthErrorKind.quotaExhausted:
        return _OtpSendThrottle.quotaCooldown;
      case AuthErrorKind.sendThrottled:
        final genannt = befund.retryAfter ?? Duration.zero;
        return genannt > _OtpSendThrottle.cooldown
            ? genannt
            : _OtpSendThrottle.cooldown;
      case AuthErrorKind.rateLimited:
        return _OtpSendThrottle.cooldown;
      // A 5xx says nothing about sending: locking the button for it would
      // punish the user for a server outage.
      case AuthErrorKind.serverFault:
      case AuthErrorKind.unavailable:
      case AuthErrorKind.offline:
      case AuthErrorKind.emailTaken:
      case AuthErrorKind.emailInvalid:
      case AuthErrorKind.passwordSameAsOld:
      case AuthErrorKind.passwordWeak:
      case AuthErrorKind.currentPasswordRequired:
      case AuthErrorKind.currentPasswordInvalid:
      case AuthErrorKind.codeRejected:
      case AuthErrorKind.unknown:
        return Duration.zero;
    }
  }

  /// Catches the server's throttle error and stamps the guard with the wait it
  /// really implies, so the countdown shows when sending resumes instead of
  /// inviting blind retries.
  ///
  /// [trotzdem] marks this call as the one escape out of the running lock. It
  /// is spent the moment the request LEAVES, whatever comes back.
  Future<void> _sendGuarded(
    String email,
    Future<void> Function() versand, {
    bool trotzdem = false,
  }) async {
    try {
      await versand();
    } catch (error) {
      final befund = classifyAuthError(error);
      final sperre = _sperrDauer(befund);
      if (sperre > Duration.zero) {
        // [trotzdem] carries into the new stamp: the escape is one per lock,
        // and a failed escape must not hand out the next one. Only the quota
        // GUESS is marked as such — a server-named wait gets no escape.
        _stamp(
          email,
          resetAttempts: false,
          cooldown: sperre,
          bypassUsed: trotzdem,
          estimated: befund.kind == AuthErrorKind.quotaExhausted,
        );
        if (mounted) {
          _waitTicked = false;
          _waitHint = switch (befund.kind) {
            AuthErrorKind.quotaExhausted => (_) => _l10n.authCodeQuotaExhausted,
            AuthErrorKind.rateLimited => (_) => _l10n.authCodeRateLimited,
            _ => _drosselHinweis,
          };
        }
      } else if (trotzdem) {
        // ...and the same holds when the answer implies NO wait at all: a 500,
        // an `unexpected_failure`, a dead radio cell. Stamping only on
        // throttle-shaped errors left `bypassUsed` false, so the link came back
        // and every tap was another real request during the running lock — six
        // measured in one 30-minute block (hole 1). The escape is a try, not a
        // success promise; it is used up because it went out.
        _markBypassUsed(email);
      }
      rethrow;
    }
    // A mail really went out: the lock is over and its escape with it.
    _stamp(
      email,
      resetAttempts: true,
      cooldown: _OtpSendThrottle.cooldown,
    );
  }

  // A code can outlive the page (back, app restart). Entering it needs no
  // further mail and leaves both the send cooldown and attempt count intact.
  void _enterExistingCode() {
    if (_busy || _step != _Step.email) return;
    if (!isPlausibleAccountEmail(_guardEmail)) {
      setState(() => _error = _l10n.authErrorInvalidEmail);
      return;
    }
    setState(() {
      _step = _Step.code;
      _error = null;
      _waitHint = null;
    });
  }

  /// [trotzdem] is the escape described on [_resend] — same rule, same one
  /// shot, only from the ADDRESS step, where a first send can run straight into
  /// the quota and there is no resend link yet (P4-03b, hole 2).
  Future<void> _sendCode({bool trotzdem = false}) async {
    if (_busy || _step != _Step.email) return;
    final email = _email.text.trim();
    if (!isPlausibleAccountEmail(email)) {
      setState(() => _error = _l10n.authErrorInvalidEmail);
      return;
    }
    // The state for this address arrived while typing (_onEmailChanged); this
    // only reads what is already there — awaiting storage would stall the very
    // first send.
    final rest = _remainingSeconds();
    if (rest > 0 && !trotzdem) {
      _showWait(rest);
      return;
    }
    await _run(() async {
      await _sendGuarded(
        email,
        () => widget.authRepository.sendPasswordReset(email),
        trotzdem: trotzdem,
      );
      if (!mounted) return;
      setState(() {
        _step = _Step.code;
        _message = _l10n.authCodeSentNeutral(kAccountCodeLength);
      });
    });
  }

  /// [trotzdem] is the escape out of a lock this app only GUESSED at
  /// ([_sperreIstSchaetzung]): it sends once despite the countdown. See
  /// [_OtpSendThrottle.quotaCooldown] — the mail bucket refills gradually and
  /// the server never says when, so the server is the only authority on
  /// whether the next mail goes out.
  ///
  /// One escape per lock, and it is spent as soon as it goes out — a throttle
  /// answer, a 500 and a dead radio cell all consume it alike. Only a send that
  /// really produced a mail lifts the lock and gives the next one back.
  Future<void> _resend({bool trotzdem = false}) async {
    if (_busy || _step != _Step.code) return;
    final email = _guardEmail;
    final rest = _remainingSeconds();
    if (rest > 0 && !trotzdem) {
      _showWait(rest);
      return;
    }
    await _run(() async {
      await _sendGuarded(
        email,
        () => _isRecovery
            ? widget.authRepository.sendPasswordReset(email)
            : widget.authRepository.resendSignupCode(email),
        trotzdem: trotzdem,
      );
      if (!mounted) return;
      _code.clear();
      setState(() => _message = _l10n.authCodeResent);
    });
  }

  Future<void> _verify() async {
    if (_busy || _step != _Step.code || _locked) return;
    final code = _code.text.trim();
    if (code.length != kAccountCodeLength) {
      setState(() {
        _waitHint = null;
        _error = _l10n.authCodeErrorLength(kAccountCodeLength);
      });
      return;
    }
    final email = _guardEmail;
    await _run(() async {
      try {
        if (_isRecovery) {
          final recovery = await widget.authRepository
              .verifyRecoveryCode(email: email, code: code);
          if (!mounted || !_ownsCurrentRoute) {
            await recovery.close();
            return;
          }
          setState(() {
            _recovery = recovery;
            _step = _Step.password;
          });
        } else {
          await widget.authRepository
              .verifySignupCode(email: email, code: code);
          if (!mounted) return;
          finishOwnRoute(context, (flow: widget.flow, email: email));
        }
      } catch (error) {
        // Only a truly REJECTED code counts: a network or throttle error means
        // the server never checked it.
        if (classifyAuthError(error).kind == AuthErrorKind.codeRejected) {
          _countFailedAttempt(email);
          if (_locked) {
            // This attempt just triggered the lockout; from here the standing
            // hint in build() owns the message. Rethrowing would let `_run`
            // put the code-specific text into `_error`, which takes precedence
            // over that hint even though the field is locked.
            return;
          }
        }
        rethrow;
      }
    });
  }

  Future<void> _savePassword() async {
    if (_busy || _step != _Step.password) return;
    if (_password.text.length < kAccountMinPasswordLength) {
      setState(() => _error =
          _l10n.authErrorPasswordTooShort(kAccountMinPasswordLength));
      return;
    }
    await _run(() async {
      final recovery = _recovery;
      if (recovery == null) return;
      try {
        await recovery.updatePassword(_password.text);
      } catch (_) {
        if (mounted && !recovery.isActive) {
          setState(() {
            _recovery = null;
            _step = _Step.code;
            _passwordVisible = false;
            _code.clear();
            _password.clear();
          });
        }
        rethrow;
      }
      if (!mounted) return;
      // The update is final, even if a dialog now covers this form. Never
      // commit a different form's autofill context or dismiss its route.
      if (_ownsCurrentRoute) TextInput.finishAutofillContext();
      finishOwnRoute(context, (flow: widget.flow, email: _guardEmail));
    });
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    // The password update may already have reached the server. Keep its
    // result visible even when Android Back bypasses the disabled header.
    canPop: !(_step == _Step.password && _busy),
    child: _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    final gesperrt = _locked && _step == _Step.code;
    // A CURRENT error (e.g. a failed resend during the lockout) outranks the
    // lockout's standing hint; without `_error` the hint shows. The reverse
    // order swallowed every later error once locked, making the link look dead
    // (W3).
    final fehlerText = _error ??
        _waitHint?.call(_cooldownSeconds) ??
        (gesperrt ? _l10n.authCodeTooManyAttempts : null);
    // Only notes about the CODE itself tint the cells; a send throttle or an
    // outage is not the typed code's fault.
    final codeFehler = gesperrt ||
        _error == _l10n.authCodeErrorRejected ||
        _error == _l10n.authCodeErrorLength(kAccountCodeLength);
    final t = context.t;
    final l10n = _l10n;
    final email = _email.text.trim();
    return SecureScreenGuard(
      child: Scaffold(
        key: const ValueKey('auth-code-screen'),
        backgroundColor: t.bg,
        body: SafeArea(
          child: AuthPageLayout(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
            // One autofill context: the password manager sees e-mail and new
            // password together and is told when they are final.
            child: AutofillGroup(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Own header instead of a Material AppBar: the AppBar drew
                  // its scheme surface over the page ground (F2-01).
                  Row(
                    children: [
                      HeaderIconButton(
                        key: const ValueKey('auth-code-back'),
                        icon: AppIcons.chevronLeft,
                        onTap: _busy
                            ? null
                            : () => Navigator.of(context).maybePop(),
                        semanticLabel: l10n.authBackSemanticLabel,
                      ),
                      const Spacer(),
                      MediaQuery.withNoTextScaling(
                        child: EatovaWordmark(
                          fontSize: 24,
                          textColor: t.ink,
                          ringColor: t.accent,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 28),
                  if (_isRecovery) ...[
                    Text(
                      l10n.authRecoveryProgress(_step.index + 1, 3)
                          .toUpperCase(),
                      semanticsLabel:
                          l10n.authRecoveryProgress(_step.index + 1, 3),
                      style: AppType.sectionEyebrow(t.accentText),
                    ),
                    const SizedBox(height: 10),
                    ExcludeSemantics(
                      child: Row(
                        children: [
                          for (var index = 0; index < 3; index++) ...[
                            if (index > 0) const SizedBox(width: 6),
                            Expanded(
                              child: AnimatedContainer(
                                duration: motionDuration(
                                  context,
                                  const Duration(milliseconds: 280),
                                ),
                                curve: Curves.easeOutCubic,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: index <= _step.index
                                      ? t.accent
                                      : t.softFill,
                                  borderRadius: BorderRadius.circular(rPill),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                  // The step's disc sits beside the title, not above it: an
                  // anchor for the eye that costs no height.
                  Row(
                    children: [
                      AuthIconDisc(
                        icon: switch (_step) {
                          _Step.email => AppIcons.lockReset,
                          _Step.code => AppIcons.markEmailUnread,
                          _Step.password => AppIcons.key,
                        },
                        active: true,
                        size: 46,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: AuthHeadline(
                          switch (_step) {
                            _Step.email => l10n.authCodeTitleEmail,
                            _Step.code => l10n.authCodeTitleCode,
                            _Step.password => l10n.authCodeTitlePassword,
                          },
                          style: AppType.display(
                            32,
                            color: t.ink,
                            height: 1.06,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(switch (_step) {
                    _Step.email => l10n.authCodeSubtitleEmail(
                      kAccountCodeLength,
                    ),
                    _Step.code =>
                      _isRecovery
                          ? l10n.authCodeSubtitleRecovery(email)
                          : l10n.authCodeSubtitleSignup(email),
                    _Step.password => l10n.authCodeSubtitlePassword,
                  }, style: AppType.ui(
                    15.5,
                    weight: FontWeight.w500,
                    color: t.ink2,
                    height: 1.45,
                  )),
                  const SizedBox(height: 26),
                  if (_step == _Step.email) ...[
                    AuthField(
                      fieldKey: const ValueKey('code-email-field'),
                      controller: _email,
                      label: l10n.authFieldEmailLabel,
                      hint: l10n.authFieldEmailHint,
                      icon: AppIcons.alternateEmail,
                      enabled: !_busy,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.done,
                      autocorrect: false,
                      enableSuggestions: false,
                      autofillHints: const [AutofillHints.email],
                      onSubmitted: (_) => _sendCode(),
                    ),
                  ],
                  if (_step == _Step.code) ...[
                    _CodeField(
                      fieldKey: const ValueKey('code-field'),
                      controller: _code,
                      enabled: !_busy && !gesperrt,
                      error: codeFehler,
                      onSubmitted: _verify,
                    ),
                  ],
                  if (_step == _Step.password) ...[
                    AuthField(
                      fieldKey: const ValueKey('code-password-field'),
                      controller: _password,
                      label: l10n.authCodeTitlePassword,
                      hint: l10n.authFieldPasswordHint,
                      icon: AppIcons.lock,
                      enabled: !_busy,
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.newPassword],
                      obscure: !_passwordVisible,
                      autocorrect: false,
                      enableSuggestions: false,
                      onSubmitted: (_) => _savePassword(),
                      trailing: AuthPasswordToggle(
                        toggleKey: const ValueKey('code-toggle-password'),
                        visible: _passwordVisible,
                        showLabel: l10n.authShowPasswordTooltip,
                        hideLabel: l10n.authHidePasswordTooltip,
                        onTap: () => setState(
                          () => _passwordVisible = !_passwordVisible,
                        ),
                      ),
                    ),
                  ],
                  if (fehlerText != null) ...[
                    const SizedBox(height: 16),
                    AuthInlineNote(
                      noteKey: const ValueKey('code-error'),
                      text: fehlerText,
                      tone: AuthNoteTone.error,
                      // Announce a wait once, without interrupting every tick.
                      liveRegion: _waitHint == null || !_waitTicked,
                    ),
                  ],
                  if (_message != null) ...[
                    SizedBox(height: fehlerText == null ? 16 : 10),
                    AuthInlineNote(
                      noteKey: const ValueKey('code-message'),
                      text: _message!,
                      tone: AuthNoteTone.info,
                    ),
                  ],
                  const SizedBox(height: 24),
                  AuthPrimaryButton(
                    buttonKey: const ValueKey('code-primary'),
                    label: switch (_step) {
                      _Step.email => l10n.authCodeRequestCta,
                      _Step.code => l10n.authCodeVerifyCta,
                      _Step.password => l10n.authCodeSavePasswordCta,
                    },
                    loading: _busy,
                    enabled: !_busy && !gesperrt,
                    onTap: switch (_step) {
                      _Step.email => _sendCode,
                      _Step.code => _verify,
                      _Step.password => _savePassword,
                    },
                  ),
                  // The ADDRESS step needs the escape too (P4-03b, hole 2):
                  // when the very FIRST send runs into the quota, the screen
                  // never reaches the code step, so there is no resend link
                  // and — before this — no way out at all for half an hour.
                  if (_step == _Step.email && _auswegSichtbar) ...[
                    const SizedBox(height: 12),
                    _ausweg(l10n, t, onTap: () => _sendCode(trotzdem: true)),
                  ],
                  if (_step == _Step.email) ...[
                    const SizedBox(height: 12),
                    Center(
                      child: AuthTextLink(
                        linkKey: const ValueKey('code-enter-existing'),
                        label: l10n.authEnterCodeCta,
                        onTap: _busy ? null : _enterExistingCode,
                      ),
                    ),
                  ],
                  if (_step == _Step.code) ...[
                    const SizedBox(height: 12),
                    Center(
                      child: AuthTextLink(
                        linkKey: const ValueKey('code-resend'),
                        label: _cooldownSeconds > 0
                            ? _countdownLabel(_cooldownSeconds)
                            : l10n.authCodeResendCta,
                        // Counting down it reads as waiting, ready as the
                        // accent action; the tap works either way.
                        emphasis: _cooldownSeconds <= 0,
                        icon: _cooldownSeconds > 0
                            ? AppIcons.schedule
                            : null,
                        // The tap stays enabled during the cooldown so
                        // _resend can say how long is left; a dead link
                        // would leave the user guessing.
                        onTap: _busy ? null : () => _resend(),
                      ),
                    ),
                    if (_auswegSichtbar)
                      _ausweg(l10n, t, onTap: () => _resend(trotzdem: true)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Keep the invisible field's handles hidden, but let Flutter build its
// adaptive menu. EmptyTextSelectionControls alone also hides Paste.
class _CodeSelectionControls extends EmptyTextSelectionControls
    with TextSelectionHandleControls {}

/// The [kAccountCodeLength]-digit code as a row of soft cells (two groups of
/// four), one per digit, with the next cell to fill marked while the field
/// has focus.
///
/// ONE real [TextField] lies over the whole row, transparent: it takes the
/// taps, the keyboard, paste and the one-time-code autofill, and carries the
/// spoken name. The cells are its picture only ([ExcludeSemantics]). Cells
/// follow the input language: `field` at rest, `fieldFocus` for the active
/// cell (plus an accent caret bar, so focus never rests on the fill alone),
/// `fieldError` while a code error shows; no hairline, no ring.
class _CodeField extends StatelessWidget {
  const _CodeField({
    required this.fieldKey,
    required this.controller,
    required this.enabled,
    required this.error,
    required this.onSubmitted,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final bool enabled;

  /// A code error is showing: every cell takes the error tint.
  final bool error;
  final VoidCallback onSubmitted;

  static const double _gap = 6;
  static const double _groupGap = 14;
  static const double _maxCell = 52;
  static final _selectionControls = _CodeSelectionControls();

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final label = context.l10n.authCodeFieldLabel;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    // No visible caption: the page title right above already says "enter
    // code"; the field keeps [label] as its spoken name.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The `Focus` ancestor only observes (cannot take focus, skipped in
        // traversal): `Focus.of` rebuilds the cells on focus changes.
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          includeSemantics: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              const half = kAccountCodeLength ~/ 2;
              final cellWidth = ((constraints.maxWidth -
                          _gap * (kAccountCodeLength - 2) -
                          _groupGap) /
                      kAccountCodeLength)
                  .clamp(0.0, _maxCell);
              // Taller with large text, never a sliver: the digit scales
              // down to the cell (FittedBox) rather than overflow it.
              final cellHeight = (cellWidth * 1.3 * scale.clamp(1.0, 1.35))
                  .clamp(56.0, 76.0);
              final focused = Focus.of(context).hasFocus;
              return SizedBox(
                height: cellHeight,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: ExcludeSemantics(
                        child: ValueListenableBuilder<TextEditingValue>(
                          valueListenable: controller,
                          builder: (context, value, _) {
                            final digits = value.text;
                            final active = focused && enabled
                                ? digits.length.clamp(0, kAccountCodeLength - 1)
                                : -1;
                            Widget cell(int index) => _CodeCell(
                              digit: index < digits.length
                                  ? digits[index]
                                  : null,
                              active: index == active,
                              caret: index == active &&
                                  digits.length < kAccountCodeLength,
                              error: error,
                              width: cellWidth,
                            );
                            return Opacity(
                              opacity: enabled ? 1 : 0.55,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  for (var i = 0; i < kAccountCodeLength; i++)
                                    ...[
                                      if (i == half)
                                        const SizedBox(width: _groupGap)
                                      else if (i > 0)
                                        const SizedBox(width: _gap),
                                      cell(i),
                                    ],
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    Positioned.fill(
                      // Spoken name for the field; without it a screen
                      // reader only reads the dot hint.
                      child: Semantics(
                        label: label,
                        // The glyphs are drawn by the cells; a transparent
                        // selection keeps paste working without painting
                        // highlight boxes over them.
                        child: DefaultSelectionStyle(
                          selectionColor: t.accent.withValues(alpha: 0),
                          child: TextField(
                            key: fieldKey,
                            controller: controller,
                            enabled: enabled,
                            autofocus: true,
                            showCursor: false,
                            // The cells mark the position; no handle art.
                            selectionControls: _selectionControls,
                            keyboardType: TextInputType.number,
                            // Without this hint the password manager never
                            // offers the code.
                            autofillHints: const [AutofillHints.oneTimeCode],
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(
                                kAccountCodeLength,
                              ),
                            ],
                            textAlign: TextAlign.center,
                            textAlignVertical: TextAlignVertical.center,
                            onSubmitted: (_) => onSubmitted(),
                            // Tiny and centred: the invisible text keeps the
                            // selection handles' touch area inside the cells,
                            // off the button below.
                            style: AppType.ui(
                              2,
                              color: t.ink.withValues(alpha: 0),
                            ),
                            decoration: InputDecoration(
                              // One placeholder per digit; the cells show
                              // the empty state, so it stays invisible.
                              hintText: '·' * kAccountCodeLength,
                              hintStyle: AppType.ui(
                                2,
                                color: t.ink2.withValues(alpha: 0),
                              ),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              disabledBorder: InputBorder.none,
                              filled: false,
                              isCollapsed: true,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// One digit cell of [_CodeField].
class _CodeCell extends StatelessWidget {
  const _CodeCell({
    required this.digit,
    required this.active,
    required this.caret,
    required this.error,
    required this.width,
  });

  final String? digit;
  final bool active;
  final bool caret;
  final bool error;
  final double width;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final fill = error
        ? t.fieldError
        : active
        ? t.fieldFocus
        : t.field;
    final value = digit;
    return AnimatedContainer(
      duration: motionDuration(context, const Duration(milliseconds: 140)),
      curve: Curves.easeOut,
      width: width,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(rChip),
        boxShadow: softShadow(t),
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: value != null
          ? FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: AppType.display(26, color: t.ink, height: 1),
              ),
            )
          : caret
          ? Container(
              width: 2.5,
              height: 24,
              decoration: BoxDecoration(
                color: t.accent,
                borderRadius: BorderRadius.circular(rPill),
              ),
            )
          : Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: t.inkFaint,
                shape: BoxShape.circle,
              ),
            ),
    );
  }
}
