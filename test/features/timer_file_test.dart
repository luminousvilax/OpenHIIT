import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:background_hiit_timer/media_files.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openhiit/core/db/database.dart';
import 'package:openhiit/core/db/repositories/timer_repository.dart';
import 'package:openhiit/core/db/tables.dart';
import 'package:openhiit/core/media/media_store.dart';
import 'package:openhiit/core/models/timer_type.dart';
import 'package:openhiit/core/providers/timer_provider/timer_provider.dart';
import 'package:openhiit/features/import_export_timers/utils/timer_file.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers/crop_image.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final originalStore = MediaStore.instance;
  late Directory temp;
  late MediaStore store;
  late TimerProvider provider;
  late File package;
  late TimerType timer;
  late Uint8List png;
  final mp3 = Uint8List.fromList('ID3test cue'.codeUnits);

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    final dbDir = await Directory.systemTemp.createTemp('openhiit-test-db-');
    await databaseFactory.setDatabasesPath(dbDir.path);
    final image = await stripedImage();
    png = await imagePng(image);
    image.dispose();
    addTearDown(() async {
      await (await DatabaseManager().database).close();
      await dbDir.delete(recursive: true);
    });
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final db = await DatabaseManager().database;
    for (final table in [
      timerTableName,
      timeSettingsTableName,
      soundSettingsTableName,
      intervalTableName
    ]) {
      await db.delete(table);
    }
    temp = await Directory.systemTemp.createTemp('openhiit-package-');
    package = File('${temp.path}/训练.openhiit');
    store = MediaStore.instance = MediaStore(
        directory: Directory('${temp.path}/media'),
        isWorkoutRunning: () async => false);
    provider = TimerProvider();
    await provider.loadTimers();
    timer = TimerType.empty()
      ..id = 'first'
      ..name = '训练 A'
      ..activities = ['Squat', 'Rest']
      ..activeIntervals = 2
      ..timeSettings.workTime = 25
      ..timeSettings.restTime = 5
      ..timeSettings.restarts = 1
      ..timeSettings.breakTime = 10
      ..soundSettings.restSound = ''
      ..soundSettings.endSound = 'ding';
  });

  tearDown(() async {
    provider.dispose();
    MediaStore.instance = originalStore;
    await temp.delete(recursive: true);
  });

  Future<void> attachMedia() async {
    final cue = await store.importBytes(mp3, name: '开练 🎵.mp3', audio: true);
    timer.soundSettings
      ..workSound = cue
      ..breakSound = cue;
    timer.backgrounds['work'] =
        await store.importCroppedImage(png, name: '背景.jpg');
    timer.backgrounds['rest'] =
        await store.importBytes(png, name: '风景.png', audio: false);
  }

  Future<int> restore({bool copy = false}) =>
      TimerFile.importFile(package, provider, confirmCopy: (_) async => copy);

  Future<void> newInstallation() async {
    await (await store.directory).delete(recursive: true);
    store = MediaStore.instance = MediaStore(
        directory: Directory('${temp.path}/restored'),
        isWorkoutRunning: () async => false);
  }

  Future<List<File>> mediaFiles() async {
    final root = await store.directory;
    if (!await root.exists()) return [];
    return root
        .list(recursive: true)
        .where((f) => f is File)
        .cast<File>()
        .toList();
  }

  test('a full backup survives loss of all originals and a database reload',
      () async {
    await attachMedia();
    final other = timer.copyNew()..name = 'Workout B';
    await TimerFile.writePackage(package, [timer, other]);
    final zip = ZipDecoder().decodeBytes(await package.readAsBytes());
    expect(zip.length, 4, reason: 'One manifest and three shared files.');
    expect(utf8.decode(zip.find('manifest.json')!.content),
        isNot(contains('local:')));
    await newInstallation();

    expect(await restore(), 2);
    final loaded = await provider.loadTimers();
    expect(loaded.map((timer) => timer.name), ['训练 A', 'Workout B']);
    final first = loaded.first;
    expect(first.activities, timer.activities);
    expect(first.timeSettings.restarts, 1);
    expect(first.soundSettings.restSound, '');
    expect(first.soundSettings.endSound, 'ding');
    final cue = first.soundSettings.workSound;
    expect(cue, isNot(timer.soundSettings.workSound));
    expect(first.soundSettings.breakSound, cue);
    expect(loaded.last.soundSettings.workSound, cue);
    expect(MediaFiles.displayName(cue), '开练 🎵.mp3');
    expect(await (await store.file(cue)).readAsBytes(), mp3);
    expect(first.backgrounds, loaded.last.backgrounds);
    final crop = first.backgrounds['work']!;
    expect(MediaFiles.isCroppedImage(crop), isTrue);
    expect(MediaFiles.displayName(crop), '背景.png');
    expect(await (await store.file(crop)).readAsBytes(), png);
    expect(MediaFiles.isCroppedImage(first.backgrounds['rest']!), isFalse);
    expect(await mediaFiles(), hasLength(3));
    expect(await store.scanUnused(), isEmpty);
    final intervals = await provider.getIntervalsForTimer(first.id);
    expect(
        intervals.where((i) => i.stageType == 'work').map((i) => i.startSound),
        List.filled(4, cue));
  });

  test('restores large shared cues and skips media exclusive to a duplicate',
      () async {
    final large = Uint8List(2 * 1024 * 1024 + 25)..setAll(0, mp3);
    large.last = 17;
    final cue = await store.importBytes(large, name: 'long.mp3', audio: true);
    timer.soundSettings
      ..countdownSound = cue
      ..halfwaySound = cue
      ..endSound = cue;
    final other = timer.copyNew();
    timer.backgrounds['warmup'] =
        await store.importCroppedImage(png, name: 'skip.png');
    await TimerFile.writePackage(package, [timer, other]);
    await newInstallation();
    await provider.importTimers([TimerType.empty()..id = timer.id]);
    expect(await restore(), 1);
    final imported = (await provider.loadTimers()).first;
    expect(imported.id, other.id);
    expect(imported.backgrounds, isEmpty);
    final sound = imported.soundSettings;
    expect(sound.countdownSound, sound.halfwaySound);
    expect(sound.endSound, sound.halfwaySound);
    expect(await (await store.file(sound.endSound)).readAsBytes(), large);
    expect(await mediaFiles(), hasLength(1));
  });

  test('skip writes nothing and copy keeps the original timer and media intact',
      () async {
    await attachMedia();
    await TimerFile.writePackage(package, [timer]);
    await newInstallation();
    expect(await restore(), 1);
    final original = provider.timers.single;
    expect(await restore(), 0);
    expect(await mediaFiles(), hasLength(3));
    expect(await restore(copy: true), 1);
    final loaded = await provider.loadTimers();
    expect(loaded.map((t) => t.name), ['训练 A Copy', '训练 A']);
    expect(loaded.last.id, original.id);
    expect(loaded.last.backgrounds, original.backgrounds);
    expect(loaded.first.id, isNot(original.id));
    expect(loaded.first.timeSettings.timerId, loaded.first.id);
    expect(loaded.first.soundSettings.timerId, loaded.first.id);
    expect(loaded.first.soundSettings.workSound,
        isNot(original.soundSettings.workSound));
    expect(await mediaFiles(), hasLength(6));
  });

  test('settings-only JSON still strips device-local media references',
      () async {
    await attachMedia();
    final json = timer.toJson();
    (json['soundSettings'] as Map)['workSound'] = 'local:audio/private.mp3';
    json['backgrounds'] = timer.backgrounds;
    await package.writeAsString(jsonEncode([json]));
    await newInstallation();
    expect(await restore(), 1);
    final imported = (await provider.loadTimers()).single;
    expect(imported.backgrounds, isEmpty);
    expect(imported.soundSettings.workSound, 'short-whistle');
    expect(imported.soundSettings.restSound, '');
    expect(await mediaFiles(), isEmpty);
  });

  test('missing media fails export instead of silently dropping it', () async {
    timer.backgrounds['work'] = 'local:images/missing.png';
    await expectLater(
        TimerFile.writePackage(package, [timer]), throwsFormatException);
    expect(await package.exists(), isFalse);
  });

  test('a late SQLite error rolls back the whole import and all new media',
      () async {
    await attachMedia();
    await TimerFile.writePackage(
        package, [timer, timer.copyNew()..id = 'second']);
    await newInstallation();
    final db = await DatabaseManager().database;
    await db.execute(
        """CREATE TRIGGER reject_second BEFORE INSERT ON $timerTableName
      WHEN NEW.id = 'second' BEGIN SELECT RAISE(ABORT, 'test rollback'); END""");
    addTearDown(() => db.execute('DROP TRIGGER reject_second'));
    await expectLater(restore(), throwsA(isA<DatabaseException>()));
    expect(provider.timers, isEmpty);
    for (final table in [
      timerTableName,
      timeSettingsTableName,
      soundSettingsTableName,
      intervalTableName
    ]) {
      expect(await db.query(table), isEmpty);
    }
    expect(await mediaFiles(), isEmpty);
  });

  Future<void> writeFixture(
      {String path = 'images/test.png',
      int version = 1,
      bool omit = false,
      bool compressed = false,
      bool corrupt = false}) async {
    final record = {
      ...timer.toJson(),
      'audio': {'workSound': 'audio/cue.mp3'},
      'backgrounds': {'work': path},
    };
    final manifest = utf8.encode(jsonEncode({
      'version': version,
      'timers': [record]
    }));
    final zip = Archive()
      ..add(ArchiveFile.noCompress('manifest.json', manifest.length, manifest))
      ..add(ArchiveFile.noCompress('audio/cue.mp3', mp3.length, mp3));
    if (!omit) {
      zip.add(compressed
          ? ArchiveFile.bytes(path, png)
          : ArchiveFile.noCompress(path, png.length, png));
    }
    final bytes = ZipEncoder().encodeBytes(zip);
    if (corrupt) {
      final index = latin1.decode(bytes).indexOf(latin1.decode(png));
      bytes[index] ^= 1;
    }
    await package.writeAsBytes(bytes);
  }

  test('a bad checksum after importing a valid cue cleans up the cue',
      () async {
    await writeFixture(corrupt: true);
    await expectLater(restore(), throwsFormatException);
    expect(await mediaFiles(), isEmpty);
    expect(await TimerRepository().getAllTimers(), isEmpty);
  });

  test(
      'rejects traversal, missing entries, unsupported versions and compressed content',
      () async {
    for (final create in [
      () => writeFixture(path: 'images/../../outside.png'),
      () => writeFixture(omit: true),
      () => writeFixture(version: 2),
      () => writeFixture(compressed: true),
    ]) {
      await create();
      await expectLater(restore(), throwsFormatException);
      expect(await mediaFiles(), isEmpty);
      expect(await TimerRepository().getAllTimers(), isEmpty);
    }
  });
}
