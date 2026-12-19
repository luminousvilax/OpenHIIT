import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:openhiit/core/media/media_browser.dart';
import 'package:openhiit/core/models/timer_type.dart';
import 'package:openhiit/features/import_export_timers/utils/timer_file.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

abstract final class LocalFileUtil {
  static String _title(List<TimerType> timers, bool includeMedia) {
    final extension = includeMedia ? 'openhiit' : 'json';
    if (timers.length != 1) return 'exported_openhiit_timers.$extension';
    final name = String.fromCharCodes(timers.single.name.runes.take(50))
        .replaceAll(RegExp(r'[\x00-\x1f\x7f<>:"/\\|?*]'), '_');
    return 'exported_openhiit_timer_$name.$extension';
  }

  static Future<bool> export(List<TimerType> timers,
      {required bool includeMedia, Rect? shareOrigin}) async {
    final directory =
        await (await getTemporaryDirectory()).createTemp('openhiit-export-');
    try {
      final title = _title(timers, includeMedia);
      final file = File(p.join(directory.path, title));
      if (includeMedia) {
        await TimerFile.writePackage(file, timers);
      } else {
        await file.writeAsString(jsonEncode(timers));
      }
      if (shareOrigin != null) {
        final result = await SharePlus.instance.share(ShareParams(
          files: [
            XFile(file.path,
                mimeType: includeMedia
                    ? 'application/octet-stream'
                    : 'application/json')
          ],
          text: 'OpenHIIT Export',
          sharePositionOrigin: shareOrigin,
        ));
        return result.status == ShareResultStatus.success;
      }
      if (includeMedia && Platform.isAndroid) {
        return await MediaBrowser.channel
                .invokeMethod<bool>('savePackage', {'path': file.path}) ??
            false;
      }
      final mobile = Platform.isAndroid || Platform.isIOS;
      final path = await FilePicker.platform.saveFile(
        fileName: title,
        bytes: mobile ? await file.readAsBytes() : null,
      );
      if (path == null) return false;
      if (!mobile) await file.copy(path);
      return true;
    } finally {
      await directory.delete(recursive: true);
    }
  }

  static Future<File?> pickFile() async {
    // Android does not map the .openhiit extension to a registered MIME type.
    // Validate the file contents instead of filtering out valid packages.
    final result = await FilePicker.platform.pickFiles(type: FileType.any);
    if (result == null) return null;
    final path = result.files.single.path;
    if (path == null) throw const FormatException('Unable to open this file.');
    return File(path);
  }
}
