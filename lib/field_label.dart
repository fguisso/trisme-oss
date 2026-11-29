import 'package:flutter/material.dart';

/// A label outside the filled input stays readable in empty/focused/error states.
class FieldLabel extends StatelessWidget {
  final String label;
  final Widget child;
  const FieldLabel({super.key, required this.label, required this.child});
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(label, style: Theme.of(context).textTheme.labelLarge),
        ),
      ),
      Semantics(label: label, child: child),
    ],
  );
}
