import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'engine.dart';

Uri? reportingSource(String? value) =>
    value != null && value.length <= 4096 ? publicHttps(value) : null;

Future<void> reportContentAtSource(BuildContext context, String? value) async {
  final source = reportingSource(value);
  if (!context.mounted || source == null) return;
  final open = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Report at source'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Reports are handled by ${source.host}. Open the original page and use its reporting or contact options. You may need to sign in on that site. Yasomi does not submit a report.',
            ),
            const SizedBox(height: 12),
            SelectableText(source.toString()),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('Open source to report'),
        ),
      ],
    ),
  );
  if (open != true || !context.mounted) return;
  try {
    if (await launchUrl(source, mode: LaunchMode.externalApplication)) return;
  } catch (_) {
    // The original platform remains responsible for receiving the report.
  }
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('The original site could not be opened.')),
    );
  }
}
