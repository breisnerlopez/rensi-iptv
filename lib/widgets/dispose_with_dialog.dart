import 'package:flutter/material.dart';

/// Disposes a dialog's controllers and focus nodes once it is unmounted.
///
/// Doing it when `showDialog` completes is too early: the fields stay mounted,
/// and keep using them, for the whole closing transition.
class DisposeWithDialog extends StatefulWidget {
  const DisposeWithDialog({
    super.key,
    required this.disposables,
    required this.child,
  });

  final List<ChangeNotifier> disposables;
  final Widget child;

  @override
  State<DisposeWithDialog> createState() => _DisposeWithDialogState();
}

class _DisposeWithDialogState extends State<DisposeWithDialog> {
  @override
  void dispose() {
    super.dispose();
    for (final d in widget.disposables) {
      d.dispose();
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
