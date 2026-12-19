import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openhiit/core/models/timer_type.dart';
import 'package:openhiit/core/providers/timer_provider/timer_provider.dart';
import 'package:openhiit/features/import_export_timers/utils/functions.dart';

class _Picker extends FilePicker {
  _Picker(this.file);
  final File file;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    expect(type, FileType.any);
    return FilePickerResult([
      PlatformFile(name: 'timer.json', path: file.path, size: file.lengthSync())
    ]);
  }
}

class _Timers extends TimerProvider {
  @override
  bool timerExists(String id) => id == 'existing';

  @override
  Future<void> importTimers(List<TimerType> items) async =>
      timers.addAll(items);
}

void main() {
  testWidgets('media sharing is explicitly opt-in for both export actions',
      (tester) async {
    tester.view.physicalSize = const Size(640, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (context) {
        return TextButton(
          onPressed: () => onExportPressed(context, [TimerType.empty()]),
          child: const Text('Export'),
        );
      })),
    ));
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    expect(find.textContaining('.json'), findsOneWidget);
    await tester.tap(find.text('Include custom media'));
    await tester.pumpAndSettle();
    expect(find.textContaining('.openhiit'), findsOneWidget);
    expect(find.text('Save to device').hitTestable(), findsOneWidget);
    expect(find.text('Share external').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final action in ['Skip', 'Import Copy']) {
    testWidgets('duplicate dialog returns $action and closes progress',
        (tester) async {
      final provider = _Timers();
      addTearDown(provider.dispose);
      final directory = Directory.systemTemp.createTempSync('openhiit-dialog-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/timer.json');
      final timer = TimerType.empty()
        ..id = 'existing'
        ..name = 'Morning';
      file.writeAsStringSync(jsonEncode([timer]));
      FilePicker.platform = _Picker(file);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: Builder(builder: (context) {
          return TextButton(
            onPressed: () => onImportPressed(context, provider),
            child: const Text('Import'),
          );
        })),
      ));
      await tester.tap(find.text('Import'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Morning'), findsOneWidget);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Import').hitTestable(), findsOneWidget);
      if (action == 'Skip') {
        expect(provider.timers, isEmpty);
        expect(find.text('Nothing imported.'), findsOneWidget);
      } else {
        expect(provider.timers.single.name, 'Morning Copy');
        expect(provider.timers.single.id, isNot(timer.id));
      }
    });
  }
}
