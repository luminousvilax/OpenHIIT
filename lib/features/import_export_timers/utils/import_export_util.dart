import 'package:flutter/material.dart';
import 'package:openhiit/core/providers/timer_provider/timer_provider.dart';
import 'package:openhiit/features/import_export_timers/ui/import_copy_dialog.dart';
import 'package:openhiit/features/import_export_timers/ui/snackbars.dart';
import 'package:openhiit/features/import_export_timers/utils/file_util.dart';
import 'package:openhiit/features/import_export_timers/utils/timer_file.dart';

abstract final class ImportExportUtil {
  static Future<void> tryImport(
      BuildContext context, TimerProvider timerProvider) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final progress = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text('Importing timers…'),
          content: LinearProgressIndicator(),
        ),
      ),
    );
    try {
      final file = await LocalFileUtil.pickFile();
      if (file == null || !context.mounted) return;
      navigator.push(progress);
      final count = await TimerFile.importFile(file, timerProvider,
          confirmCopy: (name) => showImportDialog(navigator.context, name));
      if (!context.mounted) return;
      messenger.showSnackBar(count > 0
          ? successSnackbar('Successfully imported $count timers.')
          : infoSnackbar('Nothing imported.'));
    } catch (error) {
      if (!context.mounted) return;
      messenger.showSnackBar(errorSnackbar(
          error is FormatException && error.source == null
              ? error.message
              : 'Import failed. Choose a valid .openhiit or timer JSON file.'));
    } finally {
      if (progress.isActive) navigator.removeRoute(progress);
    }
  }
}
