import 'package:flutter/material.dart';
import 'package:openhiit/core/models/timer_type.dart';
import 'package:openhiit/features/import_export_timers/ui/snackbars.dart';
import 'package:openhiit/features/import_export_timers/utils/file_util.dart';

class ExportBottomSheet extends StatefulWidget {
  final List<TimerType> timers;

  const ExportBottomSheet({super.key, required this.timers});

  @override
  State<ExportBottomSheet> createState() => _ExportBottomSheetState();
}

class _ExportBottomSheetState extends State<ExportBottomSheet> {
  bool exporting = false;
  bool includeMedia = false;

  Future<void> _export({required bool share}) async {
    if (exporting) return;
    setState(() => exporting = true);
    final messenger = ScaffoldMessenger.of(context);
    final box = context.findRenderObject() as RenderBox;
    try {
      final success = await LocalFileUtil.export(widget.timers,
          includeMedia: includeMedia,
          shareOrigin:
              share ? box.localToGlobal(Offset.zero) & box.size : null);
      if (!mounted) return;
      Navigator.pop(context);
      messenger.showSnackBar(success
          ? successSnackbar(share
              ? 'Timers shared successfully.'
              : 'Timers exported successfully.')
          : infoSnackbar(share ? 'Share canceled.' : 'Nothing exported.'));
    } catch (error) {
      if (!mounted) return;
      Navigator.pop(context);
      messenger.showSnackBar(errorSnackbar(error is FormatException
          ? error.message
          : 'Unable to export timers. Check your storage and try again.'));
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !exporting,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SwitchListTile(
              title: const Text('Include custom media'),
              subtitle: Text(includeMedia
                  ? 'Workout package (.openhiit) with sounds and backgrounds'
                  : 'Timer settings only (.json)'),
              value: includeMedia,
              onChanged: exporting
                  ? null
                  : (value) => setState(() => includeMedia = value),
            ),
            if (exporting)
              const LinearProgressIndicator()
            else
              const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.download),
              title: const Text('Save to device'),
              onTap: exporting ? null : () => _export(share: false),
            ),
            ListTile(
              leading: const Icon(Icons.share),
              title: const Text('Share external'),
              onTap: exporting ? null : () => _export(share: true),
            ),
          ],
        ),
      ),
    );
  }
}
