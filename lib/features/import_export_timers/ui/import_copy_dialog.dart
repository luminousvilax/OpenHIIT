import 'package:flutter/material.dart';

Future<bool> showImportDialog(BuildContext context, String timerName) async {
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(timerName),
          content: Text(
              'A timer with this ID already exists. Import a copy of $timerName?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Skip'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Import Copy'),
            ),
          ],
        ),
      ) ??
      false;
}
