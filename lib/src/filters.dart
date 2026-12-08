import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'engine.dart';

Json localFilterInput(
  Map<String, String> text, {
  String orientation = '',
  String format = '',
  String mediaType = '',
  bool reusableOnly = false,
}) {
  final result = <String, dynamic>{};
  for (final key in ['min_width', 'min_height']) {
    final raw = (text[key] ?? '').trim();
    if (raw.isEmpty) continue;
    final value = int.tryParse(raw);
    if (value == null || value < 1 || value > 100000) {
      throw const FormatException(
        'Dimensions must be whole pixels from 1 to 100000.',
      );
    }
    result[key] = value;
  }
  for (final key in ['min_aspect', 'max_aspect']) {
    final raw = (text[key] ?? '').trim();
    if (raw.isEmpty) continue;
    final value = double.tryParse(raw);
    if (value == null || !value.isFinite || value < 0.001 || value > 1000) {
      throw const FormatException(
        'Aspect ratios must be finite values from 0.001 to 1000.',
      );
    }
    result[key] = value;
  }
  if (result['min_aspect'] != null &&
      result['max_aspect'] != null &&
      (result['min_aspect'] as double) > (result['max_aspect'] as double)) {
    throw const FormatException('Minimum aspect ratio exceeds maximum.');
  }
  for (final key in ['published_from', 'published_until']) {
    final raw = (text[key] ?? '').trim();
    if (raw.isEmpty) continue;
    final date = DateTime.tryParse(raw);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw) ||
        date == null ||
        date.year < 1 ||
        '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}' !=
            raw) {
      throw const FormatException(
        'Publication bounds must be real YYYY-MM-DD dates.',
      );
    }
    result[key] = raw;
  }
  if (result['published_from'] != null &&
      result['published_until'] != null &&
      (result['published_from'] as String).compareTo(
            result['published_until'] as String,
          ) >
          0) {
    throw const FormatException('Publication start is after the end.');
  }
  final author = (text['author_contains'] ?? '').trim();
  if (utf8.encode(author).length > 256) {
    throw const FormatException(
      'Creator search text exceeds the supported size.',
    );
  }
  if (author.isNotEmpty) result['author_contains'] = author;
  if (orientation.isNotEmpty) result['orientation'] = orientation;
  if (format.isNotEmpty) result['formats'] = [format];
  if (mediaType.isNotEmpty) result['media_types'] = [mediaType];
  if (reusableOnly) result['reusable_only'] = true;
  return result;
}

class LocalFiltersDialog extends StatefulWidget {
  const LocalFiltersDialog({super.key, required this.initial});
  final Json initial;
  @override
  State<LocalFiltersDialog> createState() => _LocalFiltersDialogState();
}

class _LocalFiltersDialogState extends State<LocalFiltersDialog> {
  static const labels = {
    'min_width': 'Minimum width in pixels',
    'min_height': 'Minimum height in pixels',
    'min_aspect': 'Minimum width/height ratio',
    'max_aspect': 'Maximum width/height ratio',
    'author_contains': 'Reported creator contains',
    'published_from': 'Reported publication from',
    'published_until': 'Reported publication until',
  };
  late final Map<String, TextEditingController> fields;
  late String orientation;
  late String format;
  late String mediaType;
  late bool reusableOnly;
  String? error;
  @override
  void initState() {
    super.initState();
    fields = {
      for (final key in labels.keys)
        key: TextEditingController(text: widget.initial[key]?.toString() ?? ''),
    };
    orientation = widget.initial['orientation'] as String? ?? '';
    format = (widget.initial['formats'] as List?)?.firstOrNull as String? ?? '';
    mediaType =
        (widget.initial['media_types'] as List?)?.firstOrNull as String? ?? '';
    reusableOnly = widget.initial['reusable_only'] == true;
  }

  @override
  void dispose() {
    for (final controller in fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Widget choice(
    String label,
    String value,
    Map<String, String> choices,
    void Function(String) update,
  ) => DropdownButtonFormField<String>(
    initialValue: value,
    decoration: InputDecoration(labelText: label),
    items: choices.entries
        .map(
          (entry) =>
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
        )
        .toList(),
    onChanged: (value) => setState(() => update(value!)),
  );
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Local metadata filters'),
    content: SizedBox(
      width: 560,
      height: MediaQuery.sizeOf(context).height * 0.65,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Applies to fetched metadata. Unknown values do not match constrained filters. Creation dates and uploaders are not inferred as publication dates or creators.',
            ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 16),
            choice('Orientation', orientation, {
              '': 'Any',
              'portrait': 'Portrait',
              'landscape': 'Landscape',
              'square': 'Square',
            }, (v) => orientation = v),
            const SizedBox(height: 12),
            choice('Reported format', format, {
              '': 'Any',
              'jpg': 'JPEG',
              'png': 'PNG',
              'webp': 'WebP',
              'gif': 'GIF',
            }, (v) => format = v),
            const SizedBox(height: 12),
            choice('Supported media type', mediaType, {
              '': 'Any',
              'image': 'Image',
              'gif': 'GIF animation',
            }, (v) => mediaType = v),
            SwitchListTile(
              title: const Text('Recognized reusable license only'),
              value: reusableOnly,
              onChanged: (v) => setState(() => reusableOnly = v),
            ),
            ...labels.entries.map(
              (entry) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  controller: fields[entry.key],
                  decoration: InputDecoration(
                    labelText: entry.value,
                    hintText: entry.key.startsWith('published_')
                        ? 'YYYY-MM-DD'
                        : null,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, <String, dynamic>{}),
        child: const Text('Reset filters'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          try {
            final values = localFilterInput(
              fields.map((key, controller) => MapEntry(key, controller.text)),
              orientation: orientation,
              format: format,
              mediaType: mediaType,
              reusableOnly: reusableOnly,
            );
            Navigator.pop(context, values);
          } on FormatException catch (failure) {
            setState(() => error = failure.message);
          }
        },
        child: const Text('Apply'),
      ),
    ],
  );
}
