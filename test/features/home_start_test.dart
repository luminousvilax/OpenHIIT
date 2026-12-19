import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openhiit/core/models/timer_type.dart';
import 'package:openhiit/core/providers/timer_creation_provider/timer_creation_provider.dart';
import 'package:openhiit/core/providers/timer_provider/timer_provider.dart';
import 'package:openhiit/features/edit_timer/ui/edit_timer.dart';
import 'package:openhiit/features/home/ui/home.dart';
import 'package:openhiit/features/run_timer/workout.dart';
import 'package:openhiit/features/whats_new/ui/whats_new_items.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SavedTimers extends TimerProvider {
  _SavedTimers(this.saved);
  final List<TimerType> saved;

  @override
  Future<List<TimerType>> loadTimers() async => saved;
}

// Check the destination before mounting the native background timer.
class _Routes extends NavigatorObserver {
  final pushed = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route);
  }

  Widget get destination =>
      (pushed.last as MaterialPageRoute).builder(navigator!.context);
}

void main() {
  late TimerType timer;
  late _Routes routes;
  late TimerCreationProvider draft;

  Future<void> showHome(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues(
        {'last_whats_new_version': WhatsNewData.version});
    routes = _Routes();
    draft = TimerCreationProvider()..clear();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<TimerProvider>(
          create: (_) => _SavedTimers([TimerType.empty()..id = 'other', timer]),
        ),
        ChangeNotifierProvider(create: (_) => draft),
      ],
      child: MaterialApp(
        navigatorObservers: [routes],
        home: const ListTimersPage(),
      ),
    ));
    await tester.pumpAndSettle();
  }

  setUp(() {
    timer = TimerType.empty()
      ..id = 'target'
      ..timerIndex = 1
      ..name = 'Morning'
      ..activeIntervals = 1
      ..activities = ['Squat']
      ..backgrounds['work'] = 'local:images/test.png'
      ..soundSettings.workSound = 'local:audio/cue.wav'
      ..timeSettings.workTime = 30;
  });

  for (final size in [const Size(320, 640), const Size(820, 420)]) {
    testWidgets('play opens only the selected workout at $size',
        (tester) async {
      await showHome(tester, size);
      final originalDraft = draft.timer;
      await tester.tap(find.byTooltip('Start Morning'));
      expect(routes.pushed, hasLength(2));
      final workout = routes.destination as RunTimer;
      expect(workout.timer, same(timer));
      expect(workout.intervals.map((i) => i.name), ['Get Ready', 'Squat']);
      expect(workout.intervals.last.startSound, 'local:audio/cue.wav');
      expect(draft.timer, same(originalDraft));
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('tapping the card still edits the saved timer', (tester) async {
    await showHome(tester, const Size(360, 720));
    await tester.tap(find.text('Morning'));
    expect((routes.destination as EditTimer).editing, isTrue);
    expect(draft.timer.id, timer.id);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an empty timer stays on the home screen', (tester) async {
    timer.timeSettings
      ..getReadyTime = 0
      ..workTime = 0;
    await showHome(tester, const Size(360, 720));
    await tester.tap(find.byTooltip('Start Morning'));
    await tester.pumpAndSettle();
    expect(routes.pushed, hasLength(1));
    expect(find.textContaining('At least one interval'), findsOneWidget);
  });
}
