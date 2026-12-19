import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:background_hiit_timer/media_files.dart';
import 'package:background_hiit_timer/models/interval_stage.dart';
import 'package:openhiit/core/media/media_store.dart';
import 'package:openhiit/core/models/timer_sound_settings.dart';
import 'package:openhiit/core/models/timer_type.dart';
import 'package:openhiit/core/providers/timer_provider/timer_provider.dart';
import 'package:uuid/uuid.dart';

/// A .openhiit file is a stored ZIP. Media paths are keys inside the package,
/// never destinations on disk. Plain JSON continues to omit all local media.
abstract final class TimerFile {
  static const _manifest = 'manifest.json';
  static const _maxManifestBytes = 4 * 1024 * 1024;
  static const _invalid =
      FormatException('Invalid or damaged workout package.');

  static Future<void> writePackage(File output, List<TimerType> timers) async {
    final store = MediaStore.instance;
    final files = <String, String>{};
    final manifest = utf8.encode(jsonEncode({
      'version': 1,
      'timers': timers.map(_packTimer).toList(),
    }));
    if (manifest.length > _maxManifestBytes) {
      throw const FormatException('Too many settings for one workout package.');
    }
    await store.exclusive(() async {
      for (final ref in timers.expand(MediaStore.referencesFor).toSet()) {
        final file = await store.file(ref);
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file ||
            stat.size <= 0 ||
            stat.size > MediaStore.maxFileBytes) {
          throw FormatException(
              'Replace or clear unavailable media: ${MediaFiles.displayName(ref)}');
        }
        files[MediaFiles.relativePath(ref)] = file.path;
      }
      await _writeZip(output.path, manifest, files);
    });
  }

  static Map<String, dynamic> _packTimer(TimerType timer) {
    _validateTimer(timer);
    final sounds = timer.soundSettings.toMap();
    return {
      ...timer.toJson(),
      'audio': {
        for (final key in TimerSoundSettings.defaults.keys)
          if (MediaFiles.isLocal(sounds[key]))
            key: MediaFiles.relativePath(sounds[key]),
      },
      'backgrounds': timer.backgrounds
          .map((stage, ref) => MapEntry(stage, MediaFiles.relativePath(ref))),
    };
  }

  // Stream from disk off the UI isolate, including the CRC calculation.
  static Future<void> _writeZip(
          String path, Uint8List manifest, Map<String, String> files) =>
      Isolate.run(() {
        final output = OutputFileStream(path);
        try {
          final zip = ZipEncoder()..startEncode(output);
          zip.add(ArchiveFile.noCompress(_manifest, manifest.length, manifest));
          for (final entry in files.entries) {
            final source = InputFileStream(entry.value);
            try {
              zip.add(
                  ArchiveFile.stream(entry.key, source)
                    ..compression = CompressionType.none,
                  autoClose: false);
            } finally {
              source.closeSync();
            }
          }
          zip.endEncode();
        } finally {
          output.closeSync();
        }
      });

  // Match the editor's three-digit fields and bound the expanded list that
  // generateIntervalsFromTimer materializes before a database write.
  static void _validateTimer(TimerType timer) {
    final times = timer.timeSettings;
    if (timer.id.isEmpty ||
        timer.activeIntervals < 0 ||
        timer.activeIntervals > 999 ||
        times.restarts < 0 ||
        times.restarts > 999 ||
        timer.activeIntervals * (times.restarts + 1) > 50000) {
      throw const FormatException('Invalid timer or too many intervals.');
    }
  }

  static Future<int> importFile(File file, TimerProvider provider,
      {required Future<bool> Function(String) confirmCopy}) async {
    final input = InputFileStream(file.path);
    final store = MediaStore.instance;
    final restored = <String, String>{};
    try {
      final entries = <String, ZipFileHeader>{};
      final packaged =
          input.length >= 4 && input.readUint32() == ZipFile.zipSignature;
      input.reset();
      final List<dynamic> records;
      if (packaged) {
        _readDirectory(input, entries);
        final manifest =
            jsonDecode(utf8.decode(_readEntry(entries.remove(_manifest))));
        if (manifest is! Map || manifest['version'] != 1) {
          throw const FormatException('Unsupported workout package version.');
        }
        records = manifest['timers'] as List;
        if (records.isEmpty) throw _invalid;
      } else {
        if (input.length > _maxManifestBytes) throw _invalid;
        records = jsonDecode(utf8.decode(input.toUint8List())) as List;
      }

      final items = [
        for (final record in records)
          _ImportedTimer(record, packaged: packaged),
      ];
      final referenced = items.expand((item) => item.paths).toSet();
      if (referenced.length != entries.length ||
          !referenced.every(entries.containsKey)) {
        throw _invalid;
      }

      final selected = <_ImportedTimer>[];
      final ids = <String>{};
      for (final item in items) {
        final timer = item.timer;
        if (provider.timerExists(timer.id) || !ids.add(timer.id)) {
          if (!await confirmCopy(timer.name)) continue;
          timer.id = const Uuid().v4();
          timer.name = '${timer.name} Copy';
        }
        selected.add(item);
      }
      if (selected.isEmpty) return 0;

      for (final item in selected) {
        for (final path in item.paths) {
          if (restored.containsKey(path)) continue;
          final bytes = _readEntry(entries[path]);
          final name = MediaFiles.displayName('local:$path');
          restored[path] = MediaFiles.isCroppedImage('local:$path')
              ? await store.importCroppedImage(bytes, name: name)
              : await store.importBytes(bytes,
                  name: name, audio: path.startsWith('audio/'));
        }
        item.applyMedia(restored);
      }
      await provider.importTimers([for (final item in selected) item.timer]);
      restored.values.forEach(store.releasePending);
      return selected.length;
    } catch (_) {
      await store.discardPending(restored.values);
      rethrow;
    } finally {
      input.closeSync();
    }
  }

  // Only read stored, regular entries. Never decompress or extract arbitrary ZIPs.
  static void _readDirectory(
      InputFileStream input, Map<String, ZipFileHeader> entries) {
    final length = input.length;
    // The writer produces a ZIP without a comment. Reject truncated files
    // before the ZIP reader searches backwards through potentially large media.
    const footerSize = 22;
    if (length < footerSize) throw _invalid;
    input.setPosition(length - footerSize);
    if (input.readUint32() != ZipDirectory.eocdSignature) throw _invalid;
    input.reset();
    final directory = ZipDirectory()..read(input);
    if (directory.fileHeaders.length !=
            directory.totalCentralDirectoryEntries ||
        directory.filePosition + footerSize != length) {
      throw _invalid;
    }
    var total = 0;
    for (final header in directory.fileHeaders) {
      final name = header.filename;
      final file = header.file!;
      final maxSize =
          name == _manifest ? _maxManifestBytes : MediaStore.maxFileBytes;
      total += header.uncompressedSize;
      if (entries.containsKey(name) ||
          file.filename != name ||
          header.compressionMethod != 0 ||
          file.compressionMethod != CompressionType.none ||
          (header.generalPurposeBitFlag | file.flags) & 1 != 0 ||
          (header.externalFileAttributes >> 16) & 0xf000 == 0xa000 ||
          header.uncompressedSize <= 0 ||
          header.uncompressedSize > maxSize ||
          header.compressedSize != header.uncompressedSize ||
          total > length) {
        throw _invalid;
      }
      entries[name] = header;
    }
  }

  static Uint8List _readEntry(ZipFileHeader? entry) {
    if (entry == null) throw _invalid;
    final bytes = entry.file!.getRawContent();
    if (bytes.length != entry.uncompressedSize ||
        getCrc32(bytes) != entry.crc32) {
      throw _invalid;
    }
    return bytes;
  }
}

class _ImportedTimer {
  final TimerType timer;
  final Map<String, String> audio;
  final Map<String, String> backgrounds;

  _ImportedTimer(Map<String, dynamic> record, {required bool packaged})
      : timer = TimerType.fromJson(record),
        audio = packaged ? Map<String, String>.from(record['audio']) : {},
        backgrounds =
            packaged ? Map<String, String>.from(record['backgrounds']) : {} {
    TimerFile._validateTimer(timer);
    for (final entry in audio.entries) {
      if (!TimerSoundSettings.defaults.containsKey(entry.key) ||
          !entry.value.startsWith('audio/')) {
        throw TimerFile._invalid;
      }
      MediaFiles.relativePath('local:${entry.value}');
    }
    for (final entry in backgrounds.entries) {
      if (!IntervalStage.values.any((stage) => stage.name == entry.key) ||
          !entry.value.startsWith('images/')) {
        throw TimerFile._invalid;
      }
      MediaFiles.relativePath('local:${entry.value}');
    }
  }

  Iterable<String> get paths => audio.values.followedBy(backgrounds.values);

  void applyMedia(Map<String, String> restored) {
    timer.backgrounds =
        backgrounds.map((key, path) => MapEntry(key, restored[path]!));
    timer.soundSettings = timer.soundSettings.copyWith({},
        updates: audio.map((key, path) => MapEntry(key, restored[path]!)));
  }
}
