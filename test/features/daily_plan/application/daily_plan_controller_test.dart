import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frelocator/core/hlc.dart';
import 'package:frelocator/core/sync_meta.dart';
import 'package:frelocator/features/daily_plan/application/daily_plan_controller.dart';
import 'package:frelocator/features/daily_plan/data/daily_plan_repository.dart';
import 'package:frelocator/features/daily_plan/application/daily_plan_logic.dart';
import 'package:frelocator/features/daily_plan/domain/daily_plan_models.dart';
import 'package:frelocator/features/task_master/domain/task_models.dart';
import 'package:frelocator/services/storage/prefs_state_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/test_container.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('duplicatePlan', () {
    test(
      'can append only selected slots without copying assignments',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'daily_plan_state_v1': _sampleState().encode(),
        });
        final container = await testContainer();
        addTearDown(container.dispose);

        await container.read(dailyPlanControllerProvider.future);
        final notifier = container.read(dailyPlanControllerProvider.notifier);

        await notifier.duplicatePlan(
          sourceDate: DateTime(2026, 4, 18),
          targetDate: DateTime(2026, 4, 20),
          sourceSlotIds: const <String>['slot-source-1'],
          includeAssignments: false,
        );

        final state = container.read(dailyPlanControllerProvider).requireValue;
        final targetPlan = state.planForDate(DateTime(2026, 4, 20))!;
        final targetSlots = state.slotsForPlan(targetPlan.id);
        final targetAssignments = state.assignments
            .where((item) => item.dailyPlanId == targetPlan.id)
            .toList();

        expect(
          targetSlots.map((item) => item.label),
          containsAll(<String>['既存枠', '朝活']),
        );
        expect(targetSlots.length, 2);
        expect(targetAssignments.map((item) => item.taskTitle), <String>[
          '既存予定',
        ]);
      },
    );

    test(
      'can replace existing plan with selected slots and assignments',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'daily_plan_state_v1': _sampleState().encode(),
        });
        final container = await testContainer();
        addTearDown(container.dispose);

        await container.read(dailyPlanControllerProvider.future);
        final notifier = container.read(dailyPlanControllerProvider.notifier);

        await notifier.duplicatePlan(
          sourceDate: DateTime(2026, 4, 18),
          targetDate: DateTime(2026, 4, 20),
          sourceSlotIds: const <String>['slot-source-2'],
          includeAssignments: true,
          replaceExisting: true,
        );

        final state = container.read(dailyPlanControllerProvider).requireValue;
        final targetPlan = state.planForDate(DateTime(2026, 4, 20))!;
        final targetSlots = state.slotsForPlan(targetPlan.id);
        final targetAssignments = state.assignments
            .where((item) => item.dailyPlanId == targetPlan.id)
            .toList();

        expect(targetSlots.map((item) => item.label), <String>['夜']);
        expect(targetAssignments.map((item) => item.taskTitle), <String>['読書']);
        expect(targetAssignments.single.startAt, DateTime(2026, 4, 20, 20));
      },
    );

    test(
      'can duplicate only selected assignments within a chosen slot',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'daily_plan_state_v1': _sampleState().encode(),
        });
        final container = await testContainer();
        addTearDown(container.dispose);

        await container.read(dailyPlanControllerProvider.future);
        final notifier = container.read(dailyPlanControllerProvider.notifier);

        await notifier.duplicatePlan(
          sourceDate: DateTime(2026, 4, 18),
          targetDate: DateTime(2026, 4, 21),
          sourceSlotIds: const <String>['slot-source-1'],
          sourceAssignmentIds: const <String>['assignment-source-2'],
          includeAssignments: true,
        );

        final state = container.read(dailyPlanControllerProvider).requireValue;
        final targetPlan = state.planForDate(DateTime(2026, 4, 21))!;
        final targetAssignments = state.assignments
            .where((item) => item.dailyPlanId == targetPlan.id)
            .toList();

        expect(targetAssignments.map((item) => item.taskTitle), <String>['散歩']);
        expect(targetAssignments.single.startAt, DateTime(2026, 4, 21, 7, 30));
        expect(targetAssignments.single.endAt, DateTime(2026, 4, 21, 8));
      },
    );

    test(
      'rejects duplicating a slot into an overlapping target slot',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'daily_plan_state_v1': _sampleState().encode(),
        });
        final container = await testContainer();
        addTearDown(container.dispose);

        await container.read(dailyPlanControllerProvider.future);
        final notifier = container.read(dailyPlanControllerProvider.notifier);

        expect(
          () => notifier.duplicatePlan(
            sourceDate: DateTime(2026, 4, 18),
            targetDate: DateTime(2026, 4, 20),
            sourceSlotIds: const <String>['slot-source-overlap'],
            includeAssignments: false,
          ),
          throwsA(isA<DailyPlanValidationException>()),
        );
      },
    );

    test('says which day is missing in the words of the button', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'daily_plan_state_v1': _sampleState().encode(),
      });
      final container = await testContainer();
      addTearDown(container.dispose);

      await container.read(dailyPlanControllerProvider.future);
      final notifier = container.read(dailyPlanControllerProvider.notifier);

      // 「複製元の DailyPlan」 named a class the user has never seen; the button
      // they pressed says 「別日から取り込む」 (M-3).
      await expectLater(
        () => notifier.duplicatePlan(
          sourceDate: DateTime(2026, 4, 1),
          targetDate: DateTime(2026, 4, 20),
        ),
        throwsA(
          isA<DailyPlanValidationException>().having(
            (error) => error.message,
            'message',
            '取り込み元の日次計画が見つかりません。',
          ),
        ),
      );
    });
  });

  group('upsertSlot', () {
    test('rejects overlapping slots within the same daily plan', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'daily_plan_state_v1': _sampleState().encode(),
      });
      final container = await testContainer();
      addTearDown(container.dispose);

      await container.read(dailyPlanControllerProvider.future);
      final notifier = container.read(dailyPlanControllerProvider.notifier);

      expect(
        () => notifier.upsertSlot(
          FreeTimeSlot(
            id: 'slot-overlap',
            dailyPlanId: 'plan-target',
            startAt: DateTime(2026, 4, 20, 9, 30),
            endAt: DateTime(2026, 4, 20, 10, 30),
            label: '重複枠',
          ),
        ),
        throwsA(isA<DailyPlanValidationException>()),
      );
    });

    Future<ProviderContainer> loaded([DailyPlanStateData? state]) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'daily_plan_state_v1': (state ?? _sampleState()).encode(),
      });
      final container = await testContainer();
      addTearDown(container.dispose);
      await container.read(dailyPlanControllerProvider.future);
      return container;
    }

    // 07:00-08:00, holding plans at 07:00 and 07:30.
    FreeTimeSlot morning(DateTime startAt, DateTime endAt) => FreeTimeSlot(
      id: 'slot-source-1',
      dailyPlanId: 'plan-source',
      startAt: startAt,
      endAt: endAt,
      label: '朝活',
    );

    test('refuses to cut a slot shorter than its plans', () async {
      final container = await loaded();
      final notifier = container.read(dailyPlanControllerProvider.notifier);

      await expectLater(
        notifier.upsertSlot(
          morning(DateTime(2026, 4, 18, 7), DateTime(2026, 4, 18, 7, 45)),
        ),
        throwsA(isA<DailyPlanValidationException>()),
      );
      final state = container.read(dailyPlanControllerProvider).requireValue;
      expect(
        state.slots.firstWhere((item) => item.id == 'slot-source-1').endAt,
        DateTime(2026, 4, 18, 8),
      );
    });

    test('a slot moved as a whole takes its plans along', () async {
      final container = await loaded();
      final notifier = container.read(dailyPlanControllerProvider.notifier);

      await notifier.upsertSlot(
        morning(DateTime(2026, 4, 18, 13), DateTime(2026, 4, 18, 14)),
      );

      final state = container.read(dailyPlanControllerProvider).requireValue;
      final plans = state.assignmentsForSlot('slot-source-1');
      expect(plans.map((item) => item.startAt), <DateTime>[
        DateTime(2026, 4, 18, 13),
        DateTime(2026, 4, 18, 13, 30),
      ]);
      expect(plans.last.endAt, DateTime(2026, 4, 18, 14));
      // Peers only take a change that carries a newer clock.
      expect(plans.first.meta.migrated, isFalse);
    });

    test('a longer slot leaves its plans where they are', () async {
      final container = await loaded();
      final notifier = container.read(dailyPlanControllerProvider.notifier);

      await notifier.upsertSlot(
        morning(DateTime(2026, 4, 18, 6), DateTime(2026, 4, 18, 9)),
      );

      final state = container.read(dailyPlanControllerProvider).requireValue;
      expect(
        state.assignmentsForSlot('slot-source-1').first.startAt,
        DateTime(2026, 4, 18, 7),
      );
    });

    test('refuses a slot that runs into the next day\'s', () async {
      final container = await loaded();
      final notifier = container.read(dailyPlanControllerProvider.notifier);
      FreeTimeSlot lateNight(DateTime endAt) => FreeTimeSlot(
        id: 'slot-night',
        dailyPlanId: 'plan-eve',
        startAt: DateTime(2026, 4, 19, 22),
        endAt: endAt,
        label: '夜ふかし',
      );

      await expectLater(
        notifier.upsertSlot(lateNight(DateTime(2026, 4, 20, 9, 30))),
        throwsA(
          isA<DailyPlanValidationException>().having(
            (error) => error.message,
            'message',
            '4/20 から始まる自由時間枠と重複しています。',
          ),
        ),
      );
      await notifier.upsertSlot(lateNight(DateTime(2026, 4, 20, 9)));
    });

    test('a slot that already overlaps can still be renamed', () async {
      final sample = _sampleState();
      final night = FreeTimeSlot(
        id: 'slot-night',
        dailyPlanId: 'plan-source',
        startAt: DateTime(2026, 4, 19, 22),
        endAt: DateTime(2026, 4, 20, 9, 30),
        label: '夜ふかし',
      );
      final container = await loaded(
        sample.copyWith(slots: <FreeTimeSlot>[...sample.slots, night]),
      );

      await container
          .read(dailyPlanControllerProvider.notifier)
          .upsertSlot(night.copyWith(label: '夜の作業'));

      final state = container.read(dailyPlanControllerProvider).requireValue;
      expect(
        state.slots.firstWhere((item) => item.id == 'slot-night').label,
        '夜の作業',
      );
    });
  });

  group('persistence failures', () {
    test('leaves the published state unchanged when saving throws', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final container = await testContainer(
        overrides: [
          dailyPlanRepositoryProvider.overrideWithValue(
            _FailingDailyPlanRepository(_sampleState()),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(dailyPlanControllerProvider.future);
      final notifier = container.read(dailyPlanControllerProvider.notifier);
      final before = container.read(dailyPlanControllerProvider).requireValue;

      await expectLater(
        notifier.upsertSlot(
          FreeTimeSlot(
            id: 'slot-new',
            dailyPlanId: 'plan-target',
            startAt: DateTime(2026, 4, 20, 14),
            endAt: DateTime(2026, 4, 20, 15),
            label: '追加枠',
          ),
        ),
        throwsA(isA<StateError>()),
      );

      final after = container.read(dailyPlanControllerProvider).requireValue;
      expect(identical(after, before), isTrue);
      expect(after.slots.map((item) => item.id), isNot(contains('slot-new')));
    });
  });

  group('mutations before the state is ready', () {
    test('report a Japanese validation error instead of crashing', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final container = await testContainer(
        overrides: [
          dailyPlanRepositoryProvider.overrideWithValue(
            _UnloadableDailyPlanRepository(),
          ),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(dailyPlanControllerProvider.notifier);

      // While the initial load is still in flight.
      await expectLater(
        notifier.deleteSlot('slot-1'),
        throwsA(
          isA<DailyPlanValidationException>().having(
            (error) => error.message,
            'message',
            'データの読み込みが完了していません。',
          ),
        ),
      );

      await expectLater(
        container.read(dailyPlanControllerProvider.future),
        throwsA(isA<StateError>()),
      );

      // And once the load has failed.
      await expectLater(
        notifier.deleteSlot('slot-1'),
        throwsA(isA<DailyPlanValidationException>()),
      );
    });
  });


  group('sortOrder stamping', () {
    test('reordering inside a slot stamps only the entries whose sortOrder moved', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'daily_plan_state_v1': _sampleState().encode(),
      });
      final container = await testContainer(now: () => 1000);
      addTearDown(container.dispose);

      await container.read(dailyPlanControllerProvider.future);
      final notifier = container.read(dailyPlanControllerProvider.notifier);

      final before = container.read(dailyPlanControllerProvider).requireValue;
      Hlc clockOf(DailyPlanStateData state, String id) =>
          state.assignments.singleWhere((item) => item.id == id).meta.clock;

      final beforeFirst = clockOf(before, 'assignment-source-1');
      final beforeSecond = clockOf(before, 'assignment-source-2');
      final beforeOther = clockOf(before, 'assignment-source-3');

      await notifier.moveAssignmentToSlot(
        assignmentId: 'assignment-source-2',
        targetSlotId: 'slot-source-1',
        beforeAssignmentId: 'assignment-source-1',
      );

      final after = container.read(dailyPlanControllerProvider).requireValue;
      expect(
        clockOf(after, 'assignment-source-2').compareTo(beforeSecond),
        greaterThan(0),
        reason: '移動した予定はスタンプされる',
      );
      expect(
        clockOf(after, 'assignment-source-1').compareTo(beforeFirst),
        greaterThan(0),
        reason: 'sortOrder が変わった予定もスタンプされる',
      );
      expect(
        clockOf(after, 'assignment-source-3'),
        beforeOther,
        reason: '別スロットの予定は触らない',
      );
      expect(
        after
            .assignmentsForSlot('slot-source-1')
            .map((item) => item.id)
            .toList(),
        <String>['assignment-source-2', 'assignment-source-1'],
      );
    });

    test('an assignment whose sortOrder did not change keeps its clock', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'daily_plan_state_v1': _threeInOneSlotState().encode(),
      });
      final container = await testContainer(now: () => 1000);
      addTearDown(container.dispose);

      await container.read(dailyPlanControllerProvider.future);
      final notifier = container.read(dailyPlanControllerProvider.notifier);

      Hlc clockOf(DailyPlanStateData state, String id) =>
          state.assignments.singleWhere((item) => item.id == id).meta.clock;

      final before = container.read(dailyPlanControllerProvider).requireValue;
      final beforeStay = clockOf(before, 'a0');
      final beforeMoved = clockOf(before, 'a2');

      // a0 stays at sortOrder 0; a1 and a2 swap places behind it.
      await notifier.moveAssignmentToSlot(
        assignmentId: 'a2',
        targetSlotId: 'slot-1',
        beforeAssignmentId: 'a1',
      );

      final after = container.read(dailyPlanControllerProvider).requireValue;
      expect(
        after.assignmentsForSlot('slot-1').map((item) => item.id).toList(),
        <String>['a0', 'a2', 'a1'],
      );
      expect(
        clockOf(after, 'a0'),
        beforeStay,
        reason: '同じスロットでも sortOrder が変わらない予定はスタンプしない',
      );
      expect(
        clockOf(after, 'a2').compareTo(beforeMoved),
        greaterThan(0),
      );
    });
  });

  group('tombstone / live id coexistence', () {
    test('re-adding a deleted slot drops its tombstone', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'daily_plan_state_v1': _sampleState().encode(),
      });
      final container = await testContainer(now: () => 1000);
      addTearDown(container.dispose);

      await container.read(dailyPlanControllerProvider.future);
      final notifier = container.read(dailyPlanControllerProvider.notifier);

      await notifier.deleteSlot('slot-target-1');
      await notifier.upsertSlot(
        FreeTimeSlot(
          id: 'slot-target-1',
          dailyPlanId: 'plan-target',
          startAt: DateTime(2026, 4, 20, 9),
          endAt: DateTime(2026, 4, 20, 10),
          label: '復活枠',
        ),
      );

      final state = container.read(dailyPlanControllerProvider).requireValue;
      expect(state.deletedSlots, isEmpty);
      expect(state.slots.where((item) => item.id == 'slot-target-1'), hasLength(1));
      expect(
        (state.toJson()['slots'] as List)
            .where((dynamic item) => (item as Map)['id'] == 'slot-target-1'),
        hasLength(1),
      );
    });
  });

  group('tombstones', () {
    test('deleteSlot tombstones the slot and its assignments', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'daily_plan_state_v1': _sampleState().encode(),
      });
      final container = await testContainer(now: () => 1000);
      addTearDown(container.dispose);

      await container.read(dailyPlanControllerProvider.future);
      final notifier = container.read(dailyPlanControllerProvider.notifier);

      await notifier.deleteSlot('slot-target-1');

      final state = container.read(dailyPlanControllerProvider).requireValue;
      expect(state.slots.any((item) => item.id == 'slot-target-1'), isFalse);
      expect(
        state.assignments.any((item) => item.id == 'assignment-target-1'),
        isFalse,
      );
      expect(state.deletedSlots.single.id, 'slot-target-1');
      expect(state.deletedAssignments.single.id, 'assignment-target-1');
      expect(state.deletedSlots.single.meta.isDeleted, isTrue);
    });

    test('duplicatePlan with replaceExisting tombstones replaced records and uses deterministic ids', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'daily_plan_state_v1': _sampleState().encode(),
      });
      final container = await testContainer(now: () => 1000);
      addTearDown(container.dispose);

      await container.read(dailyPlanControllerProvider.future);
      final notifier = container.read(dailyPlanControllerProvider.notifier);

      final source = DateTime(2026, 4, 18);
      final target = DateTime(2026, 4, 20);
      final first = await notifier.duplicatePlan(
        sourceDate: source,
        targetDate: target,
        sourceSlotIds: const <String>['slot-source-2'],
        replaceExisting: true,
      );
      final state1 = container.read(dailyPlanControllerProvider).requireValue;
      expect(state1.deletedSlots, hasLength(1));
      expect(state1.deletedAssignments, hasLength(1));
      final copiedId = state1.slotsForPlan(first.id).single.id;
      expect(copiedId, matches(RegExp(r'^slot-[0-9a-f]{16}$')));

      await notifier.duplicatePlan(
        sourceDate: source,
        targetDate: target,
        sourceSlotIds: const <String>['slot-source-2'],
        replaceExisting: true,
      );
      final state2 = container.read(dailyPlanControllerProvider).requireValue;
      expect(
        state2.slotsForPlan(first.id).single.id,
        isNot(copiedId),
        reason: '世代カウンタで墓標と衝突しない',
      );
    });
  });
}

class _UnloadableDailyPlanRepository extends DailyPlanRepository {
  _UnloadableDailyPlanRepository() : super(PrefsStateStore());

  @override
  Future<DailyPlanStateData> load() async {
    throw StateError('storage unavailable');
  }
}

class _FailingDailyPlanRepository extends DailyPlanRepository {
  _FailingDailyPlanRepository(this._state) : super(PrefsStateStore());

  final DailyPlanStateData _state;

  @override
  Future<DailyPlanStateData> load() async => _state;

  @override
  Future<void> save(DailyPlanStateData state) async {
    throw StateError('storage unavailable');
  }
}

DailyPlanStateData _sampleState() {
  final sourcePlan = DailyPlan(
    id: 'plan-source',
    date: DateTime(2026, 4, 18),
    createdAt: DateTime(2026, 4, 18, 8),
    updatedAt: DateTime(2026, 4, 18, 8),
  );
  final targetPlan = DailyPlan(
    id: 'plan-target',
    date: DateTime(2026, 4, 20),
    createdAt: DateTime(2026, 4, 20, 8),
    updatedAt: DateTime(2026, 4, 20, 8),
  );

  return DailyPlanStateData(
    plans: <DailyPlan>[sourcePlan, targetPlan],
    slots: <FreeTimeSlot>[
      FreeTimeSlot(
        id: 'slot-source-1',
        dailyPlanId: sourcePlan.id,
        startAt: DateTime(2026, 4, 18, 7),
        endAt: DateTime(2026, 4, 18, 8),
        label: '朝活',
      ),
      FreeTimeSlot(
        id: 'slot-source-2',
        dailyPlanId: sourcePlan.id,
        startAt: DateTime(2026, 4, 18, 20),
        endAt: DateTime(2026, 4, 18, 21),
        label: '夜',
      ),
      FreeTimeSlot(
        id: 'slot-source-overlap',
        dailyPlanId: sourcePlan.id,
        startAt: DateTime(2026, 4, 18, 9, 30),
        endAt: DateTime(2026, 4, 18, 10, 30),
        label: '重複候補',
      ),
      FreeTimeSlot(
        id: 'slot-target-1',
        dailyPlanId: targetPlan.id,
        startAt: DateTime(2026, 4, 20, 9),
        endAt: DateTime(2026, 4, 20, 10),
        label: '既存枠',
      ),
    ],
    assignments: <SlotTaskAssignment>[
      SlotTaskAssignment(
        id: 'assignment-source-1',
        dailyPlanId: sourcePlan.id,
        slotId: 'slot-source-1',
        taskId: 'task-1',
        taskTitle: '洗濯',
        taskKind: TaskKind.mustDo,
        startAt: DateTime(2026, 4, 18, 7),
        endAt: DateTime(2026, 4, 18, 7, 30),
        sortOrder: 0,
      ),
      SlotTaskAssignment(
        id: 'assignment-source-2',
        dailyPlanId: sourcePlan.id,
        slotId: 'slot-source-1',
        taskId: 'task-4',
        taskTitle: '散歩',
        taskKind: TaskKind.wantToDo,
        startAt: DateTime(2026, 4, 18, 7, 30),
        endAt: DateTime(2026, 4, 18, 8),
        sortOrder: 1,
      ),
      SlotTaskAssignment(
        id: 'assignment-source-3',
        dailyPlanId: sourcePlan.id,
        slotId: 'slot-source-2',
        taskId: 'task-2',
        taskTitle: '読書',
        taskKind: TaskKind.wantToDo,
        startAt: DateTime(2026, 4, 18, 20),
        endAt: DateTime(2026, 4, 18, 20, 30),
        sortOrder: 0,
      ),
      SlotTaskAssignment(
        id: 'assignment-target-1',
        dailyPlanId: targetPlan.id,
        slotId: 'slot-target-1',
        taskId: 'task-3',
        taskTitle: '既存予定',
        taskKind: TaskKind.mustDo,
        startAt: DateTime(2026, 4, 20, 9),
        endAt: DateTime(2026, 4, 20, 9, 30),
        sortOrder: 0,
      ),
    ],
  );
}

/// One slot holding three explicitly stamped assignments, so a reorder can be
/// observed against real clocks rather than the migrated sentinel.
DailyPlanStateData _threeInOneSlotState() {
  final plan = DailyPlan(
    id: 'plan-1',
    date: DateTime(2026, 4, 18),
    createdAt: DateTime(2026, 4, 18, 8),
    updatedAt: DateTime(2026, 4, 18, 8),
    meta: SyncMeta.stamp(const Hlc(physical: 5, counter: 0, deviceId: 'seed'),
        DateTime.utc(2026, 4, 18, 8)),
  );
  SlotTaskAssignment assignment(String id, int order, DateTime start) =>
      SlotTaskAssignment(
        id: id,
        dailyPlanId: plan.id,
        slotId: 'slot-1',
        taskId: 'task-$id',
        taskTitle: id,
        taskKind: TaskKind.mustDo,
        startAt: start,
        endAt: start.add(const Duration(minutes: 30)),
        sortOrder: order,
        meta: SyncMeta.stamp(
          Hlc(physical: 5, counter: order, deviceId: 'seed'),
          DateTime.utc(2026, 4, 18, 8),
        ),
      );
  return DailyPlanStateData(
    plans: <DailyPlan>[plan],
    slots: <FreeTimeSlot>[
      FreeTimeSlot(
        id: 'slot-1',
        dailyPlanId: plan.id,
        startAt: DateTime(2026, 4, 18, 9),
        endAt: DateTime(2026, 4, 18, 11),
        label: '午前',
        meta: SyncMeta.stamp(
          const Hlc(physical: 5, counter: 9, deviceId: 'seed'),
          DateTime.utc(2026, 4, 18, 8),
        ),
      ),
    ],
    assignments: <SlotTaskAssignment>[
      assignment('a0', 0, DateTime(2026, 4, 18, 9)),
      assignment('a1', 1, DateTime(2026, 4, 18, 9, 30)),
      assignment('a2', 2, DateTime(2026, 4, 18, 10)),
    ],
  );
}
