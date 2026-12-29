// The server's meal plan meets local state: a plan saved while the first
// load is still on its way survives it, and the server's conversion receipt
// replaces a locally logged date.

import '../support/recipe_read_fake.dart';
import '../support/sync_session_fixture.dart';
import 'dart:async';
import 'dart:convert';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase/supabase.dart';
import 'package:eatova/src/app/home_store.dart';
import 'package:eatova/src/models/fitness_recipe.dart';
import 'package:eatova/src/models/logged_meal.dart';
import 'package:eatova/src/models/planned_meal.dart';
import 'package:eatova/src/models/user_profile.dart';
import 'package:eatova/src/services/eatova_sync.dart';
import 'package:eatova/src/services/health_service.dart';
import 'package:eatova/src/services/local_cache.dart';
import 'package:eatova/src/services/notification_service.dart';
import '../outbox/outbox_test_helpers.dart' as h;
import 'package:eatova/src/services/meals_sync.dart';

final now = DateTime(2026, 9, 10, 12);
PlannedMeal plan() => PlannedMeal.create(
  recipe: recipeCatalogDe.first,
  day: now,
  slot: MealSlot.dinner,
);

Future<HomeStore> fixture(
  Future<http.Response> Function(http.Request) handler,
) async {
  final cache = LocalCache(InMemoryKeyValueStore(), 'A');
  await cache.writeProfile(const UserProfile(onboardingCompleted: true));
  final client = SupabaseClient(
    'https://ci.invalid',
    'ci-dummy-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient(handler),
  );
  await signInSyncFixture(client, 'A');
  final store = HomeStore(
    sync: EatovaSync.forUser(client, 'A'),
    debugCache: cache,
    health: const NoopHealthService(),
    notificationService: const NoopNotificationService(),
    initialUserName: 'Fixture',
    emitSnack: h.SnackCapture().call,
  );
  addTearDown(() async {
    store.dispose();
    await client.dispose();
  });
  return store;
}

http.Response respond(http.Request req, Object? body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
  request: req,
);
http.Response defaults(http.Request req) => emptyRecipeReadResponse(req) ?? respond(
  req,
  req.url.path.endsWith('/profiles')
      ? null
      : req.url.path.endsWith('/lifetime_stats')
      ? {}
      : [],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('a conversion on another device wins over edit and removal', () {
    return withClock(Clock.fixed(now), () async {
      final edited = plan(), removed = plan();
      final store = await fixture((req) async {
        if (req.url.path.endsWith('/rpc/load_meal_plan')) {
          return respond(req, {
            'plans': [edited.toJson(), removed.toJson()],
            'checks': <dynamic>[],
          });
        }
        if (req.url.path.endsWith('/rpc/apply_sync_operation')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final id = body['p_entity_id'];
          final eaten = (id == edited.id ? edited : removed)
              .copyWith(eatenAt: now)
              .toJson();
          return respond(req, {
            'operation_id': body['p_operation_id'],
            'kind': body['p_kind'],
            'entity_id': id,
            'result': {'planned_meal': eaten},
            'current_state': {'entity_deleted': false, 'planned_meal': eaten},
          });
        }
        return defaults(req);
      });
      await h.bootUntilIdle(store);
      await h.pumpUntil(() => store.plannedMeals.length == 2);
      await expectLater(
        store.editPlannedMeal(edited.copyWith(servings: 2)),
        throwsA(isA<MealPlanAlreadyEaten>()),
      );
      await expectLater(
        store.removePlannedMeal(removed),
        throwsA(isA<MealPlanAlreadyEaten>()),
      );
      expect(store.plannedMeals.where((p) => p.isEaten), hasLength(2));
      expect(store.pendingOutbox, isEmpty);
    });
  });

  test('a server removal cannot confirm an edit or count a conversion', () {
    return withClock(Clock.fixed(now), () async {
      final edited = plan(), eaten = plan();
      final store = await fixture((req) async {
        if (req.url.path.endsWith('/rpc/load_meal_plan')) {
          return respond(req, {
            'plans': [edited.toJson(), eaten.toJson()],
            'checks': <dynamic>[],
          });
        }
        if (req.url.path.endsWith('/rpc/apply_sync_operation')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final id = body['p_entity_id'];
          final removed = (id == edited.id ? edited : eaten)
              .copyWith(removed: true)
              .toJson();
          return respond(req, {
            'operation_id': body['p_operation_id'],
            'kind': body['p_kind'],
            'entity_id': id,
            'result': {'entity_deleted': true, 'planned_meal': removed},
            'current_state': {
              'entity_deleted': true,
              'planned_meal': removed,
              if (id == eaten.id) 'meal_deleted': true,
            },
          });
        }
        return defaults(req);
      });
      await h.bootUntilIdle(store);
      await h.pumpUntil(() => store.plannedMeals.length == 2);
      await expectLater(
        store.editPlannedMeal(edited.copyWith(servings: 2)),
        throwsStateError,
      );
      await expectLater(store.eatPlannedMeal(eaten.id), throwsStateError);
      expect(store.pendingOutbox, isEmpty);
      expect(store.plannedMeals, isEmpty);
      expect(store.loggedMeals, isEmpty);
      expect(store.lifetimeStats.mealsLogged, 0);
      expect(store.lifetimeStats.currentStreak, 0);
    });
  });

  test(
    'server-only plans must survive a save during the initial load',
    () async {
      await withClock(Clock.fixed(now), () async {
        final old = plan(), fresh = plan();
        final started = Completer<void>(), release = Completer<void>();
        var loads = 0;
        final store = await fixture((req) async {
          if (req.url.path.endsWith('/rpc/load_meal_plan')) {
            loads++;
            if (!started.isCompleted) started.complete();
            await release.future;
            return respond(req, {
              'plans': [old.toJson()],
              'checks': <dynamic>[],
            });
          }
          return defaults(req);
        });
        store.start();
        await started.future;
        await store.savePlannedMeal(fresh);
        release.complete();
        await h.pumpUntil(() => !store.mealPlansLoading);
        expect(store.mealPlansLoadFailed, isFalse);
        expect(store.plannedMeals.map((p) => p.id).toSet(), {old.id, fresh.id});
        expect(loads, 2);
      });
    },
  );
  test(
    'a remote conversion receipt must replace a stale locally logged date',
    () async {
      await withClock(Clock.fixed(now), () async {
        final p = plan();
        final remoteReceipt = p.copyWith(eatenAt: DateTime(2026, 9, 9, 12));
        var reads = 0;
        final store = await fixture((req) async {
          if (req.url.path.endsWith('/rpc/load_meal_plan')) {
            return respond(req, {
              'plans': [(reads++ == 0 ? p : remoteReceipt).toJson()],
              'checks': <dynamic>[],
            });
          }
          if (req.url.path.endsWith('/rpc/apply_sync_operation')) {
            final body = (jsonDecode(req.body) as Map).cast<String, dynamic>();
            final conversion = <String, dynamic>{
              'plan': remoteReceipt.toJson(),
              'created': false,
              'stats': {
                'meals_logged': 1,
                'current_streak': 3,
                'last_workout_date': '2026-09-09',
              },
              'meal': {
                'id': p.id,
                'logged_at': '2026-09-09T12:00:00',
                'local_day': '2026-09-09',
                'forced_slot': 'dinner',
                'payload': mealResultToJson(
                  p.recipe.toMealResultForServings(1),
                ),
              },
            };
            return respond(req, {
              'operation_id': body['p_operation_id'],
              'kind': body['p_kind'],
              'entity_id': body['p_entity_id'],
              'result': {'meal_plan_conversion': conversion},
              'current_state': {'planned_meal': remoteReceipt.toJson(), 'meal_deleted': false, 'lifetime_stats': conversion['stats']},
            });
          }
          return defaults(req);
        });
        await h.bootUntilIdle(store);
        await h.pumpUntil(() => store.plannedMeals.isNotEmpty);
        await store.eatPlannedMeal(p.id);
        await store.retryMealPlans();
        expect(store.plannedMeals.single.eatenAt, remoteReceipt.eatenAt);
        expect(store.loggedMeals.single.effectiveLocalDay, '2026-09-09');
        expect(store.lifetimeStats.mealsLogged, 1);
        expect(store.lifetimeStats.currentStreak, 3);
      });
    },
  );
}
