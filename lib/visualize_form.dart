import 'dart:convert';

import 'package:flutter/material.dart';

final _fieldId = RegExp(r'^[a-z][a-z0-9_-]{0,31}$');
final _number = RegExp(r'^-?\d+(?:[.,]\d+)?(?:[eE][+-]?\d+)?$');
final _header = RegExp(r'^<!-- trisme-form\r?\n');

class VisualizeFormSpec {
  final String id;
  final List<VisualizeField> fields;
  final bool readsHtml;
  const VisualizeFormSpec._(this.id, this.fields, this.readsHtml);

  static VisualizeFormSpec? parse(String html) {
    // The header is plain data read by Flutter, without interpreting the HTML.
    final source = html.trimLeft();
    final header = _header.firstMatch(source);
    if (header == null) return null;
    final end = source.indexOf('-->', header.end);
    if (end < 0 || end - header.end > 4096) throw const FormatException();
    final decoded = jsonDecode(source.substring(header.end, end));
    if (decoded is! Map<String, dynamic> ||
        decoded['id'] is! String ||
        !_fieldId.hasMatch(decoded['id']) ||
        decoded['fields'] is! List) {
      throw const FormatException();
    }
    final rows = decoded['fields'] as List;
    final sourceType = decoded['source'];
    if (sourceType != null && sourceType != 'html') {
      throw const FormatException();
    }
    if (rows.isEmpty || rows.length > 8) throw const FormatException();
    final ids = <String>{};
    final fields = <VisualizeField>[];
    for (final row in rows) {
      final field = VisualizeField._parse(row);
      if (!ids.add(field.id)) throw const FormatException();
      fields.add(field);
    }
    return VisualizeFormSpec._(
      decoded['id'],
      List.unmodifiable(fields),
      sourceType == 'html',
    );
  }

  Map<String, Object> validatedValues(Map<String, String> values) => {
    for (final field in fields) field.id: field.parse(values[field.id] ?? ''),
  };

  Map<String, Object> readHtmlValues(Object snapshot) {
    final values = snapshot is String ? jsonDecode(snapshot) : snapshot;
    if (values is! Map ||
        values.length != fields.length ||
        fields.any((field) => values[field.id] is! String)) {
      throw const FormatException();
    }
    return validatedValues({
      for (final field in fields) field.id: values[field.id] as String,
    });
  }

  String encodeMessage(Map<String, Object> values) =>
      'Dados do Visualize\n${jsonEncode({'visualize': id, 'values': values})}';

  String message(Map<String, String> values) =>
      encodeMessage(validatedValues(values));
}

class VisualizeField {
  final String id, label, initialValue;
  final bool numeric;
  final num? min, max;
  const VisualizeField._(
    this.id,
    this.label,
    this.initialValue,
    this.numeric,
    this.min,
    this.max,
  );

  static VisualizeField _parse(Object? row) {
    if (row is! Map<String, dynamic> ||
        row['id'] is! String ||
        !_fieldId.hasMatch(row['id']) ||
        row['label'] is! String ||
        !['text', 'number'].contains(row['type'])) {
      throw const FormatException();
    }
    final label = (row['label'] as String).trim();
    if (label.isEmpty ||
        label.length > 64 ||
        label.contains(RegExp(r'[\x00-\x1f]'))) {
      throw const FormatException();
    }
    final value = row['value'];
    if (row['type'] == 'text') {
      if (value != null &&
          (value is! String ||
              value.length > 256 ||
              value.contains(RegExp(r'[\r\n]')))) {
        throw const FormatException();
      }
      return VisualizeField._(
        row['id'],
        label,
        value as String? ?? '',
        false,
        null,
        null,
      );
    }
    final min = row['min'], max = row['max'];
    if ([value, min, max].any((v) => v != null && (v is! num || !v.isFinite)) ||
        (min is num && max is num && min > max)) {
      throw const FormatException();
    }
    return VisualizeField._(
      row['id'],
      label,
      value?.toString() ?? '',
      true,
      min as num?,
      max as num?,
    );
  }

  int get maxLength => numeric ? 32 : 256;

  Object parse(String input) {
    if (input.trim().isEmpty) {
      throw const FormatException('Preencha este campo.');
    }
    if (input.length > maxLength) {
      throw FormatException('Use até $maxLength caracteres.');
    }
    if (!numeric) return input;
    final raw = input.trim();
    final value = _number.hasMatch(raw)
        ? num.tryParse(raw.replaceAll(',', '.'))
        : null;
    if (value == null || !value.isFinite) {
      throw const FormatException('Informe um número válido.');
    }
    if (min != null && value < min!) throw FormatException('O mínimo é $min.');
    if (max != null && value > max!) throw FormatException('O máximo é $max.');
    return value;
  }
}

class VisualizeForm extends StatefulWidget {
  final VisualizeFormSpec spec;
  final Future<void> Function(String)? onSend;
  const VisualizeForm({super.key, required this.spec, required this.onSend});

  @override
  State<VisualizeForm> createState() => _VisualizeFormState();
}

class _VisualizeFormState extends State<VisualizeForm> {
  final _form = GlobalKey<FormState>();
  bool _sending = false;

  Future<void> _send() async {
    final send = widget.onSend;
    final form = _form.currentState;
    if (_sending || send == null || form == null || !form.validate()) return;
    _values.clear();
    form.save();
    final message = widget.spec.message(_values);
    FocusScope.of(context).unfocus();
    setState(() => _sending = true);
    try {
      await send(message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  final _values = <String, String>{};

  @override
  Widget build(BuildContext context) => Form(
    key: _form,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Dados para enviar na conversa',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 12),
          for (final (index, field) in widget.spec.fields.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextFormField(
                key: ValueKey('visualize-field-${field.id}'),
                initialValue: field.initialValue,
                autovalidateMode: AutovalidateMode.onUserInteractionIfError,
                maxLength: field.maxLength,
                keyboardType: field.numeric
                    ? const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      )
                    : TextInputType.text,
                textInputAction: index + 1 == widget.spec.fields.length
                    ? TextInputAction.done
                    : TextInputAction.next,
                decoration: InputDecoration(
                  labelText: field.label,
                  counterText: '',
                ),
                validator: (input) {
                  try {
                    field.parse(input ?? '');
                    return null;
                  } on FormatException catch (failure) {
                    return failure.message;
                  }
                },
                onSaved: (input) => _values[field.id] = input ?? '',
              ),
            ),
          FilledButton.icon(
            key: const ValueKey('visualize-send'),
            onPressed: _sending || widget.onSend == null ? null : _send,
            icon: const Icon(Icons.arrow_upward_rounded),
            label: const Text('Enviar ao Hermes'),
          ),
        ],
      ),
    ),
  );
}
