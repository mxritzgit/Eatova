// The device copy of the AI consent (review 2026-10-19): one encrypted slot
// per account in the store's cache, read back as written, unreadable shapes
// count as "no consent". Only a pending withdrawal survives logout.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:eatova/src/app/ai_trust.dart';
import 'package:eatova/src/app/home_store.dart';
import 'package:eatova/src/models/ai_consent.dart';
import 'package:eatova/src/services/health_service.dart';
import 'package:eatova/src/services/local_cache.dart';
import 'package:eatova/src/services/notification_service.dart';
import 'package:eatova/src/widgets/common/app_snack.dart';

import '../support/ai_trust_fakes.dart';
import '../support/atomic_store_faults.dart';

class _DelayedStore extends InMemoryKeyValueStore {
  final gate = Completer<void>();

  @override
  Future<KeyValueCommit> writeBatch(
    Map<String, String?> changes, {
    Map<String, int> expectedVersions = const {},
  }) async {
    await gate.future;
    return super.writeBatch(changes, expectedVersions: expectedVersions);
  }
}

class _PlainStore implements KeyValueStore {
  _PlainStore(this.inner);

  final KeyValueStore inner;

  @override
  Future<String?> getString(String key) => inner.getString(key);

  @override
  Future<void> setString(String key, String value) =>
      inner.setString(key, value);

  @override
  Future<void> remove(String key) => inner.remove(key);
}

void _noopSnack(
  String message, {
  IconData icon = Icons.info_outline_rounded,
  SnackTone tone = SnackTone.positive,
  Duration? duration,
  SnackBarAction? action,
}) {}

HomeStore _store(LocalCache cache) => HomeStore(
  sync: null,
  health: const NoopHealthService(),
  notificationService: const NoopNotificationService(),
  initialUserName: 'Test',
  emitSnack: _noopSnack,
  debugCache: cache,
);

final AiConsentRecord _grant = AiConsentRecord(
  version: kAiConsentVersion,
  granted: true,
  healthData: true,
  decidedAt: DateTime.utc(2026, 10, 19, 9, 30),
);

void main() {
  test('der Store schreibt und liest die Entscheidung im Kontoslot', () async {
    final storage = InMemoryKeyValueStore();
    final store = _store(LocalCache(storage, 'A'));
    addTearDown(store.dispose);

    expect(await store.readAiConsent(), isNull);
    await store.writeAiConsent(_grant);

    expect(storage.snapshot.keys, contains('eatova.v1.ai_consent.A'));
    expect(await store.readAiConsent(), _grant);
    expect((await store.readAiConsent())!.allowsAi, isTrue);
  });

  test('ein offener Widerruf bleibt offen', () async {
    final store = _store(LocalCache(InMemoryKeyValueStore(), 'A'));
    addTearDown(store.dispose);
    final pending = AiConsentRecord.withdrawal(DateTime.utc(2026, 10, 19, 10));

    await store.writeAiConsent(pending);
    final read = await store.readAiConsent();

    expect(read?.pendingUpload, isTrue);
    expect(read?.allowsAi, isFalse);
  });

  test('unlesbare Formen sind keine Einwilligung', () {
    expect(AiConsentRecord.fromJson(null), isNull);
    expect(AiConsentRecord.fromJson(const {'granted': true}), isNull);
    expect(
      AiConsentRecord.fromJson(const {
        'version': 1,
        'granted': false,
        'healthData': true,
        'decidedAt': '2026-10-19T09:30:00Z',
      }),
      isNull,
      reason: 'health data only with a grant',
    );
    expect(
      AiConsentRecord.fromJson(const {
        'version': 1,
        'granted': true,
        'healthData': true,
        'decidedAt': '2026-10-19T09:30:00Z',
        'pendingUpload': true,
      }),
      isNull,
      reason: 'only a withdrawal can be pending',
    );
    expect(AiConsentRecord.fromJson(_grant.toJson()), _grant);
  });

  test('nur beim Abmelden ueberlebt ein laufender Widerruf, bis dasselbe '
      'Konto ihn hochlaedt', () async {
    for (final atomic in [true, false]) {
      for (final logout in [true, false]) {
        final row = 'atomic: $atomic, logout: $logout';
        final delayed = _DelayedStore();
        final KeyValueStore storage = atomic ? delayed : _PlainStore(delayed);
        final old = LocalCache(storage, 'A');
        final pending = AiConsentRecord.withdrawal(kLoggedAt);
        final writing = old.writeAiConsent(pending.toJson());
        await pumpEventQueue();
        old.close();
        final clearing = LocalCache(storage, 'A').clear(preserveOutbox: logout);
        await pumpEventQueue();
        delayed.gate.complete();
        await Future.wait([writing, clearing]);

        final cache = LocalCache(storage, 'A');
        final next = _store(cache);
        addTearDown(next.dispose);
        expect(
          await next.readAiConsent(),
          logout ? pending : null,
          reason: row,
        );
        if (!logout) continue;
        final log = FakeAiTrustLog(rows: [_grant]);
        final controller = AiTrustController(cache: next, consentLog: log);
        addTearDown(controller.dispose);
        await controller.load();
        expect(log.rows.last.granted, isFalse, reason: row);
        expect(controller.allowsAi, isFalse, reason: row);
        await cache.clear(preserveOutbox: true);
        expect(await cache.readAiConsent(), isNull, reason: row);
      }
    }
  });

  test('ein Lesefehler beim Logout verliert keinen offenen Widerruf', () async {
    final raw = InMemoryKeyValueStore();
    final storage = AtomicStoreFaults(raw);
    final cache = LocalCache(storage, 'A');
    await cache.writeAiConsent(_grant.toJson());
    await cache.writeAiConsent(AiConsentRecord.withdrawal(kLoggedAt).toJson());
    storage.beforeRead = (_) async => throw StateError('unavailable');
    await cache.clear(preserveOutbox: true);
    expect(raw.snapshot.keys, ['eatova.v1.pending_ai_withdrawal.A']);

    final log = FakeAiTrustLog(rows: [_grant]);
    final store = _store(LocalCache(storage, 'A'));
    final controller = AiTrustController(cache: store, consentLog: log);
    addTearDown(store.dispose);
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.allowsAi, isFalse);
    expect(log.latestCalls, 0);
    storage.beforeRead = null;
    await controller.retryPendingRevocations();
    expect(log.rows.last.granted, isFalse);
    expect(controller.allowsAi, isFalse);
    expect(raw.snapshot.keys, ['eatova.v1.ai_consent.A']);
  });

  test(
    'unlesbare Einwilligung blockiert die geschuetzte Bereinigung nicht',
    () async {
      const consent = 'eatova.v1.ai_consent.A';
      const profile = 'eatova.v1.profile.A';
      const session = 'eatova.v1.sync_session.A';
      final raw = InMemoryKeyValueStore({
        consent: 'unreadable',
        profile: 'profile',
        session: 'session',
      });
      final storage = AtomicStoreFaults(raw)
        ..beforeRead = (keys) async {
          if (keys.contains(consent)) throw const FormatException();
        };
      Future<void> purge(int version) => LocalCache(
        storage,
        'A',
      ).clear(preserveOutbox: true, guards: {session: version});
      await expectLater(purge(0), throwsA(isA<KeyValueConflict>()));
      expect(raw.snapshot, contains(profile));
      await purge(1);
      expect(raw.snapshot, {session: 'session'});
    },
  );

  test('ein alter offener Widerruf übersteht eine vorübergehende Lesesperre',
      () async {
    const key = 'eatova.v1.ai_consent.A';
    final pending = AiConsentRecord.withdrawal(kLoggedAt);
    final raw = InMemoryKeyValueStore({
      key: jsonEncode(pending.toJson()),
      'eatova.v1.profile.A': 'profile',
    });
    final storage = AtomicStoreFaults(raw)
      ..beforeRead = (keys) async {
        if (keys.contains(key)) throw StateError('unavailable');
      };
    await LocalCache(storage, 'A').clear(preserveOutbox: true);
    expect(raw.snapshot.keys, [key]);
    final log = FakeAiTrustLog(rows: [_grant]);
    final store = _store(LocalCache(storage, 'A'));
    final controller = AiTrustController(cache: store, consentLog: log);
    addTearDown(store.dispose);
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.allowsAi, isFalse);
    expect(log.latestCalls, 0);
    storage.beforeRead = null;
    await controller.retryPendingRevocations();
    expect(log.rows.last.granted, isFalse);
    await LocalCache(storage, 'A').clear();
    expect(raw.snapshot, isEmpty);
  });

  test('Abmelden und Kontoloeschen raeumen den Slot, Konto B bleibt', () async {
    for (final preserveOutbox in [true, false]) {
      final storage = InMemoryKeyValueStore();
      for (final user in ['A', 'B']) {
        await LocalCache(storage, user).writeAiConsent(_grant.toJson());
      }

      await LocalCache(storage, 'A').clear(preserveOutbox: preserveOutbox);

      expect(storage.snapshot.keys, isNot(contains('eatova.v1.ai_consent.A')));
      expect(storage.snapshot.keys, contains('eatova.v1.ai_consent.B'));
    }
  });
}
