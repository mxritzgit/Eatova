part of 'home_store.dart';

/// Maximum UI wait for network delivery after an acknowledged local commit.
const Duration kSyncDeliveryWindow = Duration(seconds: 3);

/// Maximum wait for a network hydration mirror before account cleanup.
const Duration kCacheSnapshotWaitBudget = Duration(seconds: 3);
mixin _HomeStoreSyncPart on _HomeStoreBase {
  List<SyncOp> _outbox = [];
  bool _outboxInitialHydrationComplete = false;
  bool _outboxHydrationFailed = false;
  Timer? _outboxRetryTimer;
  int _outboxRetryAttempt = 0;
  int _pendingMealsDelta = 0;
  int _pendingWeightLogsDelta = 0;
  String? _pendingStatsRequestId;
  final Map<String, SyncOp> _inFlightOps = {};
  // An unrelated local commit or manual retry can see a worker's shorter
  // queue before the next foreground replay claims it. Keep those IDs
  // until the associated cache rows have actually been published.
  final Map<String, SyncOp> _workerChanges = {};
  Future<void> _localMutationTail = Future<void>.value();
  Future<void>? _outboxReplayFuture;
  Future<void>? _outboxReplayFollowUp;
  Set<String> _lastReplayFailedEntities = const {};
  Future<void>? _cacheSnapshotInFlight;
  Object? _lastSyncError;
  bool _syncHintShown = false;

  /// Entities whose latest delivery attempt failed. A pending op of any other
  /// entity has not failed yet: it is on its way or waits its turn.
  final Set<String> _failedSyncEntities = {};

  /// Entities whose delivery outlasted the window without a known failure.
  /// Slowness is no failure, so their queue hint waits for a failed attempt.
  final Set<String> _syncHintOnFailure = {};
  Map<String, int> _cacheObservedVersions = const {};
  int _localCommitGeneration = 0;
  Map<String, TrainingPlanHead> _trainingHeads = {};
  List<SyncOp>? _trainingAdoptionsSource;
  List<SyncOp> _trainingAdoptionsView = const [];
  Future<void> _hydrateFromCache({List<SyncOp>? backgroundChanges});
  void _notifyRecipeSaveAcknowledged(SyncOp operation, LocalSyncResult result);

  void _observeLocalCommit(LocalMutationReceipt receipt) {
    _adoptTrainingHeads(receipt);
    // The claim lease changes on every acquire, renew and release. It fences
    // delivery, not the cache state a later snapshot commit is based on.
    final claimKey = syncClaimKey(sync?.userId ?? '');
    _cacheObservedVersions = {
      ..._cacheObservedVersions,
      for (final entry in receipt.snapshot.versions.entries)
        if (entry.key != claimKey) entry.key: entry.value,
    };
    _localCommitGeneration++;
  }

  void _adoptTrainingHeads(LocalMutationReceipt receipt) {
    final key = 'eatova.v1.training_heads.${_cache?.userId}';
    if (!receipt.snapshot.values.containsKey(key)) return;
    final raw = receipt.snapshot.values[key];
    final json = raw == null
        ? const <String, dynamic>{}
        : jsonDecode(raw) as Map;
    _trainingHeads = {
      for (final entry in json.entries)
        entry.key as String: TrainingPlanHead.fromJson({
          ...(entry.value as Map),
          'plan_id': entry.key,
        }),
    };
  }

  List<SyncOp> get pendingTrainingAdoptions {
    if (!identical(_trainingAdoptionsSource, _outbox)) {
      _trainingAdoptionsSource = _outbox;
      final next = _outbox
          .where(
            (op) =>
                op.trainingAdoption &&
                op.blockedReason == SyncBlockedReason.trainingHeadConflict,
          )
          .toList(growable: false);
      // Keep the instance while its content is the same: the Training tab
      // selects it by identity, and every outbox commit (a logged meal)
      // replaced the usually empty list and rebuilt that tab.
      final previous = _trainingAdoptionsView;
      final unchanged =
          next.length == previous.length &&
          Iterable<int>.generate(
            next.length,
          ).every((i) => identical(next[i], previous[i]));
      if (!unchanged) _trainingAdoptionsView = List.unmodifiable(next);
    }
    return _trainingAdoptionsView;
  }

  SyncOp trainingAdoptionDraft(String blockedOperationId) =>
      trainingAdoptionReviewOps(
        _outbox,
        blockedOperationId,
        requireResolvable: false,
      ).last;

  @override
  bool _trainingSourceBlocked(TrainingSessionSnapshot snapshot) {
    final head = _trainingHeads[snapshot.plan.id];
    return (head != null &&
            (head.incarnation > snapshot.plan.incarnation ||
                (head.incarnation == snapshot.plan.incarnation &&
                    head.deleted))) ||
        _outbox.any(
          (op) =>
              op.entityId == snapshot.plan.id &&
              op.trainingIncarnation == snapshot.plan.incarnation &&
              op.blockedReason == SyncBlockedReason.trainingHeadConflict,
        );
  }

  bool _trainingIntentApplies(SyncOp operation) {
    if (operation.blockedReason == SyncBlockedReason.trainingHeadConflict ||
        trainingProjectionOps(_outbox).any(
          (op) =>
              op.operationId == operation.operationId &&
              op.blockedReason == SyncBlockedReason.trainingHeadConflict,
        )) {
      return true;
    }
    final head = _trainingHeads[operation.entityId];
    final current = trainingPlans
        .where((plan) => plan.id == operation.entityId)
        .firstOrNull;
    final incarnation = operation.trainingIncarnation;
    return (current == null || incarnation >= current.incarnation) &&
        (head == null ||
            incarnation > head.incarnation ||
            (incarnation == head.incarnation &&
                (operation.isDelete || !head.deleted)));
  }

  List<SyncOp> get pendingOutbox => List.unmodifiable(_outbox);
  bool get debugOutboxRetryTimerIsActive =>
      _outboxRetryTimer?.isActive ?? false;
  int get debugOutboxRetryStage => _outboxRetryAttempt;

  bool get syncStatusReadable =>
      _cache != null &&
      _outboxInitialHydrationComplete &&
      !_outboxHydrationFailed;

  SyncBlockedReason? get syncBlockedReason => _outbox
      .map((op) => op.blockedReason)
      .whereType<SyncBlockedReason>()
      .firstOrNull;

  void _rememberWorkerChanges(List<SyncOp> persisted) {
    if (_outbox.isEmpty) return;
    final byId = {for (final op in persisted) op.operationId: op};
    for (final op in _outbox) {
      final current = byId[op.operationId];
      if (current == null || current.blockedReason != op.blockedReason) {
        _workerChanges[op.operationId] = op;
      }
    }
  }

  Future<void> syncPendingWrites({bool retryBlocked = false}) async {
    if (_outboxHydrationFailed) await _repairOutboxHydration();
    if (retryBlocked) {
      // An explicit retry starts a fresh pass, not a follow-up that skips the
      // entities that just failed.
      for (
        var running = _outboxReplayFollowUp ?? _outboxReplayFuture;
        running != null;
        running = _outboxReplayFollowUp ?? _outboxReplayFuture
      ) {
        await running;
      }
      final receipt = await _cache?.retryBlockedSyncOperations();
      // The store's own commit: a later snapshot must not take it for a
      // foreign one, even if the replay below commits nothing (claim held).
      if (receipt != null && !_disposed && !_trainingSessionEnded) {
        _rememberWorkerChanges(receipt.previousOperations);
        _observeLocalCommit(receipt);
        if (_workerChanges.isEmpty) {
          _mutate(() => _outbox = receipt.operations);
        }
      }
    }
    await _replayOutbox();
  }

  Future<void> _replayOutbox({
    bool vomTimer = false,
    Set<String> skipEntities = const {},
  }) {
    final running = _outboxReplayFuture;
    if (running != null) {
      // The running pass may already have read the queue for the last time,
      // so a commit made since then would wait for the retry timer. Requests
      // during a pass share one follow-up pass.
      // It skips the entities that just failed: they wait for the backoff.
      return _outboxReplayFollowUp ??= running
          .then<void>((_) {}, onError: (Object _, StackTrace __) {})
          .then((_) {
            _outboxReplayFollowUp = null;
            return _replayOutbox(
              vomTimer: vomTimer,
              skipEntities: _lastReplayFailedEntities,
            );
          });
    }
    late final Future<void> future;
    future = _runDurableReplay(
      vomTimer: vomTimer,
      skipEntities: skipEntities,
    ).whenComplete(() {
      if (identical(_outboxReplayFuture, future)) _outboxReplayFuture = null;
    });
    _outboxReplayFuture = future;
    return future;
  }

  Future<void> _retryTick() => _replayOutbox(vomTimer: true);
  Future<void> _flushStatsDelta() => _replayOutbox();

  Future<void> _repairOutboxHydration() async {
    final cache = _cache;
    if (cache == null || _disposed) return;
    try {
      final pending = await cache.readSyncOperations();
      if (_disposed) return;
      _outbox = pending;
      _outboxHydrationFailed = false;
      _mutate(_applyPendingOpsToState);
    } catch (error, stack) {
      _outboxHydrationFailed = true;
      unawaited(
        CrashReporter.captureSyncFailure(
          error,
          stack,
          context: 'sync-state-recovery',
        ),
      );
    }
  }

  Future<void> signOutCleanup() => _retainOwnedCache(() async {
    _trainingSessionEnded = true;
    await _localMutationTail;
    _endNotificationSession();
    try {
      await notificationService.cancelAll();
    } catch (error, stack) {
      // P2-02: a notification error must not keep the user signed in. The
      // gate cancels again once the session has ended.
      unawaited(CrashReporter.capture(error, stack,
          context: 'sign-out-notification-cancel'));
    }
    _resetHealthConnection();
    try {
      // Confirmed pending changes are retained in their encrypted namespace.
      await _clearCache(preserveOutbox: true);
    } catch (error, stack) {
      // AUTH-2: the logout journal already denies this session, so a storage
      // error must not abort the sign-out. The gate retries the purge on the
      // identity change (purgePersonalCacheFor).
      unawaited(CrashReporter.capture(error, stack,
          context: 'sign-out-cache-purge'));
    }
    IntentionalSignOut.refresh();
  });

  void flushPendingWrites() {
    unawaited(syncPendingWrites());
  }

  void _reportSyncError(
    String operation,
    Object error,
    StackTrace stack, {
    String? message,
    bool netzfehlerMelden = false,
  }) {
    dev.log('$operation failed', error: error, name: 'eatova_sync');
    unawaited(
      netzfehlerMelden
          ? CrashReporter.capture(error, stack, context: operation)
          : CrashReporter.captureSyncFailure(error, stack, context: operation),
    );
    if (_disposed) return;
    _emitSnack(
      message ?? directSyncErrorMessage(error, _l10n),
      icon: AppIcons.error,
      tone: SnackTone.error,
      duration: kSnackError,
    );
  }

  /// Deferred actions and mutations must still belong to this session.
  bool get sessionActive {
    if (_disposed || _trainingSessionEnded || (_cache?.isClosed ?? false)) {
      return false;
    }
    final owner = sync?.client.auth.currentUser;
    if (owner != null && owner.id != sync?.userId) return false;
    return _boundSyncSessionId == null ||
        _boundSyncSessionId ==
            syncSessionIdFromAccessToken(
              sync?.client.auth.currentSession?.accessToken ?? '',
            );
  }

  void _ensureMutationActive() {
    if (!sessionActive) throw StateError('Account session ended');
  }

  /// Without [awaitDelivery] the call returns after the local commit; replay
  /// still starts, and the result reports the queue right after the commit.
  Future<SyncDelivery> _commitSyncIntents(
    List<SyncOp> intents, {
    VoidCallback? publish,
    bool notifyQueued = true,
    bool awaitDelivery = true,
    String? retireTrainingSessionId,
    String? replacingTrainingAdoption,
    String? expectedTrainingDraftOperationId,
    TrainingPlanHead? resolvedTrainingHead,
  }) async {
    final commit = _localMutationTail.then((_) async {
      _ensureMutationActive();
      if (sync != null) {
        if (_outboxHydrationFailed) await _repairOutboxHydration();
        final cache = _cache;
        if (!_outboxInitialHydrationComplete ||
            _outboxHydrationFailed ||
            cache == null) {
          throw StateError('Local storage is not ready');
        }
        final guards = await _localSessionGuards(cache);
        final receipt = await cache.commitSyncOperations(
          intents,
          guards: guards,
          retireTrainingSessionId: retireTrainingSessionId,
          replacingTrainingAdoption: replacingTrainingAdoption,
          expectedTrainingDraftOperationId: expectedTrainingDraftOperationId,
          resolvedTrainingHead: resolvedTrainingHead,
        );
        _ensureMutationActive();
        _rememberWorkerChanges(receipt.previousOperations);
        _observeLocalCommit(receipt);
        _outbox = receipt.operations;
      }
      if (publish != null) _mutate(publish);
    });
    _localMutationTail = commit.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    await commit;
    if (sync == null) return SyncDelivery.delivered;
    // Publication follows COMMIT. Delivery is independent of UI durability.
    var windowExpired = false;
    if (awaitDelivery) {
      await _replayOutbox().timeout(
        kSyncDeliveryWindow,
        onTimeout: () {
          windowExpired = true;
        },
      );
    } else {
      unawaited(_replayOutbox());
    }
    _ensureMutationActive();
    final pending = _outbox.map((op) => op.operationId).toSet();
    final queued = intents
        .where((op) => pending.contains(op.operationId))
        .toList();
    final delivery = queued.isNotEmpty
        ? (_lastSyncError == null
              ? SyncDelivery.queuedRetry
              : queuedDelivery(_lastSyncError!))
        : SyncDelivery.delivered;
    if (notifyQueued && queued.isNotEmpty) {
      if (windowExpired &&
          syncBlockedReason == null &&
          !queued.any((op) => _failedSyncEntities.contains(op.entityKey))) {
        // Still on its way: claiming a failed save would be false.
        _syncHintOnFailure.addAll(queued.map((op) => op.entityKey));
      } else {
        _emitQueuedSyncHint();
      }
    }
    return delivery;
  }

  /// The once-per-episode hint that a committed write waits in the outbox.
  void _emitQueuedSyncHint() {
    if (_syncHintShown) return;
    _syncHintShown = true;
    final message = switch (syncBlockedReason) {
      SyncBlockedReason.capacity => _l10n.settingsSyncCapacity,
      SyncBlockedReason.backendUnavailable => _l10n.settingsSyncUnavailable,
      SyncBlockedReason.rejected => _l10n.settingsSyncRejected,
      SyncBlockedReason.trainingHeadConflict => _l10n.syncTrainingReviewRequired,
      null => queuedSyncHint(_lastSyncError, _l10n),
    };
    _emitSnack(
      message,
      icon: AppIcons.syncProblem,
      tone: SnackTone.neutral,
    );
  }

  Future<Map<String, int>> _localSessionGuards(LocalCache cache) async {
    final service = sync;
    final store = cache.atomicStore;
    final token = service?.client.auth.currentSession?.accessToken;
    if (service == null || store == null) {
      throw StateError('Local storage unavailable');
    }
    if (token == null && debugCache != null) return const {};
    final sessionId = syncSessionIdFromAccessToken(token ?? '');
    if (sessionId == null || sessionId != _boundSyncSessionId) {
      throw StateError('Account session unavailable');
    }
    bool current() =>
        !_disposed &&
        !_trainingSessionEnded &&
        service.client.auth.currentUser?.id == service.userId &&
        syncSessionIdFromAccessToken(
              service.client.auth.currentSession?.accessToken ?? '',
            ) ==
            sessionId;
    await SyncExecutionGuard(
      store,
    ).activate(service.userId, sessionId, isCurrentSession: current);
    final snapshot = await store.readSnapshot([syncSessionKey]);
    if (!current()) throw StateError('Account session ended');
    final state = jsonDecode(snapshot.values[syncSessionKey] ?? '{}') as Map;
    if (state['owner'] != service.userId || state['session'] != sessionId) {
      throw StateError('Account session ended');
    }
    return {syncSessionKey: snapshot.versions[syncSessionKey]!};
  }

  void _scheduleOutboxRetry() {
    if (_disposed || sync == null) return;
    if (_workerChanges.isEmpty &&
        !_outbox.any((op) => op.blockedReason == null) &&
        _pendingMealsDelta == 0 &&
        _pendingWeightLogsDelta == 0) {
      return;
    }
    if (_outboxRetryTimer?.isActive ?? false) return;
    final delay = Duration(seconds: 30 * (1 << _outboxRetryAttempt));
    _outboxRetryTimer = Timer(delay, () {
      _outboxRetryTimer = null;
      unawaited(_retryTick());
    });
  }

  void _bumpRetryStage() {
    if (_outboxRetryAttempt < 3) _outboxRetryAttempt++;
  }

  Future<void> _runDurableReplay({
    required bool vomTimer,
    Set<String> skipEntities = const {},
  }) async {
    final s = sync, cache = _cache;
    if (_disposed ||
        _trainingSessionEnded ||
        s == null ||
        cache == null ||
        !_outboxInitialHydrationComplete) {
      return;
    }
    final blocked = <String>{...skipEntities};
    _lastReplayFailedEntities = blocked;
    var succeeded = false;
    final attempted = <String>{};
    SyncExecutionClaim? claim;
    try {
      final atomic = cache.atomicStore;
      if (atomic == null) return;
      final token = s.client.auth.currentSession?.accessToken;
      if (token != null) {
        final sessionId = syncSessionIdFromAccessToken(token);
        if (sessionId == null || sessionId != _boundSyncSessionId) return;
        final guard = SyncExecutionGuard(atomic);
        await guard.activate(
          s.userId,
          sessionId,
          isCurrentSession: () =>
              !_disposed &&
              !_trainingSessionEnded &&
              s.client.auth.currentUser?.id == s.userId &&
              syncSessionIdFromAccessToken(
                    s.client.auth.currentSession?.accessToken ?? '',
                  ) ==
                  sessionId,
        );
        if (_disposed || _trainingSessionEnded) return;
        claim = await guard.tryClaim(s.userId, expectedSessionId: sessionId);
        if (claim == null) {
          // Another engine or a killed process's unexpired lease holds the
          // claim. The lease is bounded, so keep a retry armed rather than
          // waiting for the next lifecycle event.
          if (vomTimer) _bumpRetryStage();
          _scheduleOutboxRetry();
          return;
        }
      } else if (debugCache == null) {
        return;
      }
      final previous = _outbox;
      final pending = await cache.readSyncOperations(
        guards: claim?.guards ?? const {},
      );
      if (_disposed || _trainingSessionEnded) return;
      if (identical(previous, _outbox)) _rememberWorkerChanges(pending);
      if (_workerChanges.isNotEmpty) {
        final changed = _workerChanges.values.toList(growable: false);
        await _hydrateFromCache(backgroundChanges: changed);
        for (final op in changed) {
          _workerChanges.remove(op.operationId);
        }
      }
      if (identical(previous, _outbox)) _outbox = pending;
      while (attempted.length < 20) {
        if (_disposed || _trainingSessionEnded) return;
        // A lease lost mid-pass (e.g. the app was suspended past it) ends the
        // pass; breaking out still arms the retry for the remaining queue.
        if (claim != null && !await claim.renew()) break;
        _outbox = await cache.readSyncOperations(
          guards: claim?.guards ?? const {},
        );
        final entityHeads = <String, SyncOp>{};
        for (final op in _outbox) {
          entityHeads.putIfAbsent(op.entityKey, () => op);
        }
        final candidate = entityHeads.values
            .where(
              (op) =>
                  !attempted.contains(op.operationId) &&
                  !blocked.contains(op.entityKey) &&
                  op.predecessorId == null &&
                  op.blockedReason == null,
            )
            .firstOrNull;
        if (candidate == null) break;
        attempted.add(candidate.operationId);
        final op = await cache.startSyncOperation(
          candidate.operationId,
          guards: claim?.guards ?? const {},
          onCommitted: _observeLocalCommit,
        );
        if (op == null) continue;
        if (_disposed ||
            _trainingSessionEnded ||
            (claim != null && !await claim.isCurrent())) {
          break;
        }
        _inFlightOps[op.entityKey] = op;
        var delivered = false;
        try {
          final result = await dispatchSyncOp(s, op);
          delivered = true;
          if (_disposed || _trainingSessionEnded) return;
          _ensureMutationActive();
          final committed = await cache.acknowledgeSyncOperation(
            op.operationId,
            result,
            guards: claim?.guards ?? const {},
          );
          if (_disposed || _trainingSessionEnded) return;
          _outbox = committed.operations;
          _observeLocalCommit(committed);
          _adoptSyncResult(op, result);
          _notifyRecipeSaveAcknowledged(op, result);
          _lastSyncError = null;
          _failedSyncEntities.remove(op.entityKey);
          if (!_outbox.any((entry) => entry.entityKey == op.entityKey)) {
            _syncHintOnFailure.remove(op.entityKey);
          }
          succeeded = true;
        } catch (error, stack) {
          _lastSyncError = error;
          _failedSyncEntities.add(op.entityKey);
          if (_disposed || _trainingSessionEnded) return;
          _ensureMutationActive();
          blocked.add(op.entityKey);
          // A local ACK failure cannot turn accepted server work into a
          // rejected operation. Replay its frozen identity after storage heals.
          if (!delivered) {
            final receipt = await cache.recordSyncFailure(
              op.operationId,
              countAttempt: !isNetworkSyncError(error),
              blockedReason: blockedReasonForSyncError(
                error,
                attempts: op.attempts,
                kind: op.kind,
              ),
              guards: claim?.guards ?? const {},
            );
            // The store's own write: the boot snapshot must not take it for
            // a foreign commit and run the whole server load again.
            _observeLocalCommit(receipt);
            _mutate(() => _outbox = receipt.operations);
          }
          // A write whose window passed while it was still on its way.
          if (_syncHintOnFailure.remove(op.entityKey)) _emitQueuedSyncHint();
          unawaited(
            CrashReporter.captureSyncFailure(
              error,
              stack,
              context: 'outbox-replay-${op.kind.name}',
            ),
          );
        } finally {
          _inFlightOps.remove(op.entityKey);
        }
      }
    } catch (error, stack) {
      _lastSyncError = error;
      unawaited(
        CrashReporter.captureSyncFailure(
          error,
          stack,
          context: 'outbox-local-transaction',
        ),
      );
    } finally {
      try {
        await claim?.release();
      } catch (error, stack) {
        // Lease cleanup cannot undo an already committed server/local ACK.
        // Its bounded expiry permits a later dispatcher to acquire it again.
        unawaited(
          CrashReporter.captureSyncFailure(
            error,
            stack,
            context: 'outbox-claim-release',
          ),
        );
      }
    }
    if (_disposed || _trainingSessionEnded) return;
    if (_outbox.isEmpty && _workerChanges.isEmpty) {
      // A reconnect or a background worker may drain the queue before the
      // old timer fires. A later outage starts its own retry interval.
      _outboxRetryTimer?.cancel();
      _outboxRetryTimer = null;
      _outboxRetryAttempt = 0;
      _syncHintShown = false;
      _failedSyncEntities.clear();
      _syncHintOnFailure.clear();
      return;
    }
    if (succeeded) {
      _outboxRetryAttempt = 0;
    } else if (vomTimer) {
      _bumpRetryStage();
    }
    _scheduleOutboxRetry();
  }

  void _adoptSyncResult(SyncOp op, LocalSyncResult result) {
    final newer = _outbox.any((entry) => entry.entityKey == op.entityKey);
    _mutate(() {
      if (result.trainingPlan case final remote?) {
        final current = trainingPlans
            .where((plan) => plan.id == remote.id)
            .firstOrNull;
        final head = _trainingHeads[remote.id];
        if (!result.trainingHeadConflict &&
            (current == null || remote.incarnation >= current.incarnation) &&
            (head == null || remote.incarnation >= head.incarnation)) {
          _trainingPlans = [
            remote,
            ...trainingPlans.where((plan) => plan.id != remote.id),
          ];
        }
      }
      if (result.stats != null) {
        lifetimeStats = reconcileLifetimeStatsWithPending(
          result.stats!,
          lifetimeStats,
          _outbox,
        );
      }
      if (result.plan != null && !newer) {
        _putPlannedMeal(result.plan!);
        if (result.meal != null) {
          loggedMeals = [
            result.meal!,
            ...loggedMeals.where((m) => m.id != result.meal!.id),
          ];
        }
      }
      if (result.recipeRevision != null) {
        if (result.deletedRecipeSlug != null) {
          _userRecipes = _userRecipes
              .where((recipe) => recipe.slug != result.deletedRecipeSlug)
              .toList();
        }
        if (!newer ||
            (result.recipe != null && result.recipe!.slug != op.entityId)) {
          _userRecipes = [
            if (result.currentRecipe != null) result.currentRecipe!,
            ..._userRecipes.where((recipe) => recipe.slug != op.entityId),
          ];
        }
        final saved = result.recipe;
        if (saved != null && (!newer || saved.slug != op.entityId)) {
          _userRecipes = [
            saved,
            ..._userRecipes.where((recipe) => recipe.slug != saved.slug),
          ];
        }
      }
      if (result.convertedMealDeleted) {
        loggedMeals = loggedMeals
            .where((meal) => meal.id != op.entityId)
            .toList();
      }
      if (result.historyDeleted) {
        _trainingHistoryDeletedIds.add(op.entityId);
        _trainingHistory = _trainingHistoryState
            .where((entry) => entry.id != op.entityId)
            .toList();
      }
      if (result.entityDeleted) {
        switch (op.kind) {
          case SyncOpKind.mealInsert:
          case SyncOpKind.mealUpsert:
          case SyncOpKind.mealDelete:
            loggedMeals = loggedMeals
                .where((meal) => meal.id != op.entityId)
                .toList();
          case SyncOpKind.weightUpsert:
          case SyncOpKind.weightDelete:
            weightLog = weightLog.removeEntry(op.entityId);
          case SyncOpKind.trainingPlanUpsert:
          case SyncOpKind.trainingPlanDelete:
            if (!result.trainingHeadConflict &&
                result.trainingPlan == null &&
                (_trainingHeads[op.entityId]?.incarnation ?? 0) <=
                    op.trainingIncarnation) {
              _trainingPlans = trainingPlans
                  .where(
                    (plan) =>
                        plan.id != op.entityId ||
                        plan.incarnation > op.trainingIncarnation,
                  )
                  .toList();
            }
          case SyncOpKind.mealPlanUpsert:
          case SyncOpKind.mealPlanConvert:
            _plannedMeals = _plannedMeals
                .where((plan) => plan.id != op.entityId)
                .toList();
            _mealPlansVersion++;
          default:
            break;
        }
      }
      _applyPendingOpsToState();
      _refreshTodayMealTotals();
      _invalidateTrendWindow();
    });
  }

  void _applyPendingOpsToState() {
    if (_outbox.isEmpty) return;
    var mealsTouched = false;
    for (final op in trainingProjectionOps(recipeProjectionOps(_outbox))) {
      switch (op.kind) {
        case SyncOpKind.mealPlanUpsert:
          final plan = op.plannedMeal;
          if (plan != null) _putPlannedMeal(plan);
        case SyncOpKind.shoppingCheck:
          final check = op.shoppingCheckValue;
          if (check != null) {
            _shoppingChecks = {..._shoppingChecks, check.id: check.checked};
            _mealPlansVersion++;
          }
        case SyncOpKind.mealPlanConvert:
          final plan = op.plannedMeal;
          final meal = op.meal;
          if (plan == null || meal == null) break;
          _putPlannedMeal(plan);
          loggedMeals = [meal, ...loggedMeals.where((m) => m.id != meal.id)];
          if (op.trackDay && op.blockedReason != SyncBlockedReason.rejected) {
            lifetimeStats = lifetimeStats.recordTrackedDay(meal.loggedAt);
          }
          mealsTouched = true;
        case SyncOpKind.mealInsert:
        case SyncOpKind.mealUpsert:
          final meal = op.meal;
          if (meal == null) break;
          if (op.trackDay && op.blockedReason != SyncBlockedReason.rejected) {
            lifetimeStats = lifetimeStats.recordTrackedDay(meal.loggedAt);
          }
          final index = loggedMeals.indexWhere((m) => m.id == meal.id);
          if (index >= 0) {
            final next = [...loggedMeals];
            next[index] = meal;
            loggedMeals = next;
          } else {
            loggedMeals = [meal, ...loggedMeals];
          }
          mealsTouched = true;
        case SyncOpKind.mealDelete:
          loggedMeals = loggedMeals.where((m) => m.id != op.entityId).toList();
        case SyncOpKind.weightInsert:
          final kg = op.weightKg;
          final ts = op.recordedAt;
          if (kg == null || ts == null) break;
          // By id: a queued edit may already have moved the entry's time.
          if (weightLog.entries.any(
            (e) =>
                e.id == op.entityId ||
                e.id == null && e.timestamp.isAtSameMomentAs(ts),
          )) {
            break;
          }
          weightLog = weightLog.addEntry(
            WeightLogEntry(timestamp: ts, weightKg: kg, id: op.entityId),
          );
        case SyncOpKind.weightUpsert:
          final kg = op.weightKg;
          final ts = op.recordedAt;
          if (kg == null || ts == null) break;
          weightLog = weightLog.putEntry(
            WeightLogEntry(timestamp: ts, weightKg: kg, id: op.entityId),
          );
        case SyncOpKind.weightDelete:
          weightLog = weightLog.removeEntry(op.entityId);
        case SyncOpKind.favoriteUpsert:
          final fav = op.favorite;
          if (fav == null) break;
          favorites = [fav, ...favorites.where((f) => f.id != fav.id)];
        case SyncOpKind.favoriteDelete:
          favorites = favorites.where((f) => f.id != op.entityId).toList();
        case SyncOpKind.recipeUpsert:
          final recipe = op.recipe;
          if (recipe == null) break;
          _userRecipes = [
            recipe,
            ..._userRecipes.where((r) => r.slug != recipe.slug),
          ];
        case SyncOpKind.recipeDelete:
          _userRecipes = _userRecipes
              .where((r) => r.slug != op.entityId)
              .toList();
        case SyncOpKind.trainingHistoryInsert:
          final entry = op.trainingHistory;
          if (entry != null) {
            _trainingHistory = [
              entry,
              ..._trainingHistoryState.where((item) => item.id != entry.id),
            ];
          }
        case SyncOpKind.trainingHistoryDelete:
          _trainingHistory = _trainingHistoryState
              .where((entry) => entry.id != op.entityId)
              .toList();
        case SyncOpKind.trainingPlanUpsert:
          final plan = op.trainingPlan;
          if (plan == null || !_trainingIntentApplies(op)) break;
          _trainingSourceIdsKnown.add(op.entityId);
          _trainingPlans = [
            plan,
            ...trainingPlans.where((entry) => entry.id != plan.id),
          ];
        case SyncOpKind.trainingPlanDelete:
          if (!_trainingIntentApplies(op)) break;
          _trainingSourceIdsKnown.add(op.entityId);
          _trainingPlans = trainingPlans
              .where((entry) => entry.id != op.entityId)
              .toList();
        case SyncOpKind.profileUpsert:
          // Gap D, boot half: the server load sets `profile` to the old server
          // row, and the undelivered change goes back on top. The following
          // `_writeCacheSnapshot` persists exactly that state.
          final pendingProfile = op.profile;
          if (pendingProfile == null) break;
          profile = pendingProfile;
          // A profile op only ever comes from a real, hydrated profile, so it
          // IS a real source. Without this the A1 guard would stay closed and
          // `_writeCacheSnapshot` would drop the change again.
          _hydratedFromRealSource = true;
        case SyncOpKind.trackingDay:
          // Lets the optimistic streak survive a cold start: the server row
          // comes WITHOUT the day (the RPC never landed), so it goes back on
          // top. recordTrackedDay is idempotent per day.
          if (op.blockedReason == SyncBlockedReason.rejected) break;
          final tag = DateTime.tryParse(op.entityId);
          if (tag == null) break;
          lifetimeStats = lifetimeStats.recordTrackedDay(tag);
        case SyncOpKind.statsIncrement:
          // No state effect: the lifetime counters follow the server row. This
          // entry only matters during replay.
          break;
      }
    }
    if (mealsTouched) {
      // Restore server ordering (logged_at descending) after the merge.
      loggedMeals = [...loggedMeals]
        ..sort((a, b) => b.loggedAt.compareTo(a.loggedAt));
    }
  }

  void _showUndoSnackBar(String label, VoidCallback onUndo) {
    if (_disposed) return;
    _emitSnack(
      label,
      icon: AppIcons.delete,
      tone: SnackTone.error,
      action: SnackBarAction(label: _l10n.commonUndo, onPressed: onUndo),
    );
  }

  Future<bool> deleteAccount({
    Future<void> Function()? deleteRemote,
    bool Function()? isCurrentSession,
  }) => _retainOwnedCache(() async {
    try {
      _ensureMutationActive();
      if (isCurrentSession != null && !isCurrentSession()) {
        throw StateError('Account session ended');
      }
      if (deleteRemote != null) {
        await deleteRemote();
      } else {
        await sync?.deleteAccount();
      }
    } catch (e, st) {
      // The server-side reauth rejection (EX_REAUTH_REQUIRED) needs its own
      // sentence: retrying later does not help, a new mail code is required.
      _reportSyncError(
        'Konto-Löschung',
        e,
        st,
        message: deleteAccountErrorMessage(e, _l10n),
        netzfehlerMelden: true,
      );
      return false;
    }
    if (isCurrentSession != null && !isCurrentSession()) return true;
    Future<void> cleanup(Future<void> Function() action) async {
      try {
        await action();
      } catch (error, stack) {
        // Remote deletion is final. Local failure must not prevent sign-out.
        unawaited(
          CrashReporter.captureSyncFailure(
            error,
            stack,
            context: 'account-delete-local-cleanup',
          ),
        );
      }
    }

    // D9: scheduled reminders live in the OS, not in our cache — without this
    // they keep firing after the deletion.
    if (!_disposed && !_trainingSessionEnded) {
      try {
        _ensureMutationActive();
      } catch (_) {
        await cleanup(_clearCache);
        return true;
      }
      _endNotificationSession();
      await cleanup(notificationService.cancelAll);
      if (isCurrentSession != null && !isCurrentSession()) return true;
      // Another login may have arrived during the OS operation.
      try {
        _ensureMutationActive();
        _resetHealthConnection();
      } catch (_) {
        // Only the bound cache may still be cleared.
      }
    }
    // No preserveOutbox: the account is gone, so there is no delivery target.
    await cleanup(_clearCache);
    return true;
  });

  void _resetHealthConnection() {
    _healthGeneration++;
    _healthSessionEnded = true;
    health.reset();
    healthAuthState = health.authState;
    dailySteps = 0;
  }

  Future<void> _clearCache({bool preserveOutbox = false}) async {
    _trainingSessionEnded = true;
    // F1-02: a snapshot still writing (logout right after boot) must finish
    // BEFORE the purge, or its remaining slots land on cleared keys — the
    // encrypting store serialises per key, not across keys. Bounded: past the
    // budget the closed flag set by clear() turns the rest into no-ops.
    final laufend = _cacheSnapshotInFlight;
    if (laufend != null) {
      await laufend.timeout(kCacheSnapshotWaitBudget, onTimeout: () {});
    }
    final cache = _cache ?? debugCache ?? await _resolveCacheForOwner();
    final atomic = cache?.atomicStore;
    Map<String, int> guards = const {};
    if (atomic != null && sync != null) {
      final fence = await SyncExecutionGuard(atomic).invalidateForPurge(
        sync!.userId,
        expectedSessionId: _boundSyncSessionId,
      );
      if (fence == null) return;
      guards = fence;
    }
    try {
      await cache?.clear(preserveOutbox: preserveOutbox, guards: guards);
    } on KeyValueConflict {
      return;
    }
    // Own-recipe photos are files in the app directory, not in the LocalCache,
    // so they need their own call — same M-1 reasoning as the recipe row, and
    // therefore also under `preserveOutbox: true` (the outbox carries rows, not
    // bytes). Accepted consequence: a replayed recipe upsert keeps its
    // `local:` marker without bytes and falls back to the placeholder.
    await RecipeImageStore.instance.clear(
      expectedUserId: sync?.userId,
      expectedSessionId: _boundSyncSessionId,
    );
  }

  Future<LocalCache?> _resolveCacheForOwner() async {
    // Cleanup can finish after an account switch on the shared auth client.
    final userId = sync?.userId;
    if (userId == null || userId.isEmpty) return null;
    return LocalCache.create(userId);
  }

  Future<bool> _writeCacheSnapshot(Map<String, int> expectedVersions) async {
    final laufend = _cacheSnapshotInFlight;
    if (laufend != null) await laufend;
    final eigener = _writeCacheSnapshotNow(expectedVersions);
    _cacheSnapshotInFlight = eigener;
    try {
      return await eigener;
    } finally {
      if (identical(_cacheSnapshotInFlight, eigener)) {
        _cacheSnapshotInFlight = null;
      }
    }
  }

  Future<bool> _writeCacheSnapshotNow(Map<String, int> expectedVersions) async {
    final cache = _cache;
    if (cache == null || _disposed || _trainingSessionEnded) return false;
    try {
      if (expectedVersions.isEmpty) return false;
      final receipt = await cache.commitStoreSnapshot(
        expectedVersions: expectedVersions,
        profile: _hydratedFromRealSource ? profile : null,
        stats: lifetimeStats,
        meals: loggedMeals,
        favorites: favorites,
        weightLog: weightLog,
        recipes: _userRecipes,
        trainingPlans: _trainingPlansKnown ? trainingPlans : null,
        trainingHistory:
            _trainingHistoryKnown &&
                !_trainingHistoryDeletionReadFailed &&
                !_trainingHistorySlotCurrent(cache, expectedVersions)
            ? trainingHistory
            : null,
      );
      _observeLocalCommit(receipt);
    } on KeyValueConflict {
      // The snapshot predates another committed foreground/background change.
      // Adopt that database state instead of publishing stale RAM back to it.
      await _hydrateFromCache();
      return true;
    } catch (error, stack) {
      unawaited(
        CrashReporter.captureSyncFailure(
          error,
          stack,
          context: 'local-hydration-commit',
        ),
      );
    }
    return false;
  }

  /// Whether the history slot, unchanged since hydration, already holds
  /// exactly the in-memory entries: then the snapshot skips the multi-MB
  /// re-encode. Entry identity is the proof: the incremental load reuses the
  /// cached instances for every row it already knows.
  bool _trainingHistorySlotCurrent(
    LocalCache cache,
    Map<String, int> expectedVersions,
  ) {
    final cached = _trainingHistoryCached;
    if (cached == null || cached.version == null) return false;
    final key = 'eatova.v1.training_history.${cache.userId}';
    if (expectedVersions[key] != cached.version) return false;
    final current = _trainingHistoryState;
    if (current.length != cached.entries.length) return false;
    for (var i = 0; i < current.length; i++) {
      if (!identical(current[i], cached.entries[i])) return false;
    }
    return true;
  }

  Future<bool> _cacheMealPlans(Map<String, int> expectedVersions) async {
    if (_disposed || _trainingSessionEnded) return false;
    try {
      if (expectedVersions.isEmpty) return false;
      final receipt = await _cache?.commitStoreSnapshot(
        expectedVersions: expectedVersions,
        mealPlans: _plannedMeals,
        shoppingChecks: _shoppingChecks,
      );
      if (receipt != null) _observeLocalCommit(receipt);
    } on KeyValueConflict {
      await _hydrateFromCache();
      return true;
    } catch (error, stack) {
      unawaited(
        CrashReporter.captureSyncFailure(
          error,
          stack,
          context: 'local-plan-hydration',
        ),
      );
    }
    return false;
  }

  void _ensureTrainingHistoryOwner() {
    final owner = sync?.client.auth.currentUser;
    if (_disposed ||
        _trainingSessionEnded ||
        (_cache?.isClosed ?? false) ||
        (owner != null && owner.id != sync?.userId)) {
      throw StateError('Training storage unavailable');
    }
  }

  Future<void> _repairTrainingHistoryDeletions() async {
    _ensureTrainingHistoryOwner();
    if (_trainingHistoryDeletionsHydrated &&
        !_trainingHistoryDeletionReadFailed) {
      return;
    }
    final cache = _cache;
    if (cache == null) throw StateError('Training storage unavailable');
    Set<String> ids;
    try {
      ids = await cache.readTrainingHistoryDeletions();
    } catch (_) {
      _ensureTrainingHistoryOwner();
      _mutate(() => _trainingHistoryDeletionReadFailed = true);
      throw StateError('Training storage unavailable');
    }
    _ensureTrainingHistoryOwner();
    _mutate(() {
      if (_trainingHistoryDeletionReadFailed) {
        _protectedTrainingRecoveryId = _trainingSession?.sessionId;
      }
      _trainingHistoryDeletedIds.addAll(ids);
      _trainingHistoryDeletionReadFailed = false;
      _trainingHistoryDeletionsHydrated = true;
      _trainingHistory = _trainingHistoryState;
    });
  }
}
