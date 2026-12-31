import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/dispose_with_dialog.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';
import 'package:rensi_iptv/widgets/tv/tv_pin_pad.dart';

/// Shortest PIN accepted when creating one.
const int parentalPinMinLength = 4;

/// Prompts for the parental PIN to open locked content. Returns true when the
/// session is already unlocked, when no PIN is set (nothing to gate), or when
/// the entered PIN verifies; false if cancelled or wrong.
Future<bool> showParentalPinDialog(BuildContext context) async {
  final svc = ParentalService.instance;
  if (svc.isUnlocked) return true;
  if (!await svc.hasPin()) return true; // can't gate without a PIN set
  if (!context.mounted) return false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => const _ParentalPinDialog(),
  );
  return ok ?? false;
}

class _ParentalPinDialog extends StatefulWidget {
  const _ParentalPinDialog();

  @override
  State<_ParentalPinDialog> createState() => _ParentalPinDialogState();
}

class _ParentalPinDialogState extends State<_ParentalPinDialog> {
  final _controller = TextEditingController();
  bool _wrong = false;
  bool _checking = false;
  // Rate-limit brute force: after a few wrong tries, a growing cooldown disables
  // submitting (a 4-digit PIN is otherwise trivial to guess with physical access).
  int _attempts = 0;
  bool _cooldown = false;
  int _cooldownSeconds = 0;
  Timer? _cooldownTimer;

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_checking || _cooldown) return;
    setState(() => _checking = true);
    final ok = await ParentalService.instance.verifyPin(_controller.text.trim());
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      _attempts++;
      setState(() {
        _wrong = true;
        _checking = false;
        _controller.clear();
        // 3rd wrong attempt onward: exponential-ish cooldown, capped at 30s.
        if (_attempts >= 3) {
          _cooldown = true;
          final secs =
              min(30, (1 << min(_attempts - 3, 5)).clamp(1, 30)).toInt();
          _cooldownSeconds = secs;
          _cooldownTimer?.cancel();
          _cooldownTimer = Timer(Duration(seconds: secs), () {
            if (mounted) setState(() => _cooldown = false);
          });
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    if (ResponsiveHelper.isTenFoot(context)) {
      return _TvPinDialog(
        title: loc.parental_control,
        message: loc.parental_enter_pin,
        error: _cooldown
            ? loc.foc_pin_wait(_cooldownSeconds)
            : (_wrong ? loc.parental_wrong_pin : null),
        value: _controller.text,
        busy: _checking,
        onChanged: (v) => setState(() {
          _wrong = false;
          _controller.text = v;
        }),
        onSubmit: () {
          if (_controller.text.isNotEmpty) _submit();
        },
        onCancel: () => Navigator.of(context).pop(false),
      );
    }
    return AlertDialog(
      title: Text(loc.parental_control),
      content: TvFieldTraversal(
        child: TextField(
          controller: _controller,
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            labelText: loc.parental_enter_pin,
            errorText: _wrong ? loc.parental_wrong_pin : null,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(loc.cancel),
        ),
        FilledButton(
          onPressed: (_checking || _cooldown) ? null : _submit,
          child: Text(loc.confirm),
        ),
      ],
    );
  }
}

/// Asks for a new PIN twice. Returns it, or null when cancelled.
Future<String?> showNewParentalPinDialog(BuildContext context) {
  if (ResponsiveHelper.isTenFoot(context)) {
    return showDialog<String>(
      context: context,
      builder: (_) => const _TvNewPinDialog(),
    );
  }
  final first = TextEditingController();
  final second = TextEditingController();
  String? error;
  return showDialog<String>(
    context: context,
    builder: (ctx) => DisposeWithDialog(
      disposables: [first, second],
      child: StatefulBuilder(
        builder: (ctx, setLocal) {
          final loc = ctx.loc;
          final color = Theme.of(ctx).colorScheme.primary;
          void submit() {
            final pin = first.text.trim();
            final problem = pin.length < parentalPinMinLength
                ? loc.foc_pin_too_short(parentalPinMinLength)
                : (pin != second.text.trim() ? loc.foc_pin_mismatch : null);
            if (problem != null) {
              setLocal(() => error = problem);
              return;
            }
            Navigator.pop(ctx, pin);
          }

          Widget field(TextEditingController controller, String label,
                  {bool autofocus = false, String? errorText}) =>
              TextField(
                controller: controller,
                autofocus: autofocus,
                obscureText: true,
                keyboardType: TextInputType.number,
                textInputAction:
                    autofocus ? TextInputAction.next : TextInputAction.done,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onSubmitted: autofocus ? null : (_) => submit(),
                decoration: InputDecoration(
                  labelText: label,
                  prefixIcon: Icon(Icons.lock_outline, color: color),
                  errorText: errorText,
                ),
              );

          return AlertDialog(
            scrollable: true,
            title: Text(loc.parental_set_pin),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                field(first, loc.parental_pin_hint, autofocus: true),
                const SizedBox(height: 8),
                field(second, loc.foc_pin_repeat, errorText: error),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(loc.cancel),
              ),
              FilledButton(onPressed: submit, child: Text(loc.confirm)),
            ],
          );
        },
      ),
    ),
  );
}

class _TvNewPinDialog extends StatefulWidget {
  const _TvNewPinDialog();

  @override
  State<_TvNewPinDialog> createState() => _TvNewPinDialogState();
}

class _TvNewPinDialogState extends State<_TvNewPinDialog> {
  String _value = '';

  /// The first entry, once accepted; from then on the pad asks to repeat it.
  String? _chosen;
  String? _error;

  void _submit() {
    final loc = context.loc;
    if (_chosen == null) {
      setState(() {
        if (_value.length < parentalPinMinLength) {
          _error = loc.foc_pin_too_short(parentalPinMinLength);
        } else {
          _chosen = _value;
          _value = '';
          _error = null;
        }
      });
    } else if (_value == _chosen) {
      Navigator.of(context).pop(_value);
    } else {
      setState(() {
        _chosen = null;
        _value = '';
        _error = loc.foc_pin_mismatch;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return _TvPinDialog(
      title: loc.parental_set_pin,
      message: _chosen == null
          ? loc.foc_pin_new(parentalPinMinLength)
          : loc.foc_pin_repeat,
      error: _error,
      value: _value,
      onChanged: (v) => setState(() {
        _value = v;
        _error = null;
      }),
      onSubmit: _submit,
      onCancel: () => Navigator.of(context).pop(),
    );
  }
}

/// The shell both television PIN dialogs share: prompt, pad and Cancel.
class _TvPinDialog extends StatelessWidget {
  const _TvPinDialog({
    required this.title,
    required this.message,
    required this.value,
    required this.onChanged,
    required this.onSubmit,
    required this.onCancel,
    this.error,
    this.busy = false,
  });

  final String title;
  final String message;
  final String value;
  final String? error;
  final bool busy;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmit;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 48, vertical: 27),
      title: Text(title, textAlign: TextAlign.center),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // One line for both, so the pad does not move under the focus.
            Semantics(
              liveRegion: true,
              child: Text(
                error ?? message,
                textAlign: TextAlign.center,
                style: error == null ? null : TextStyle(color: scheme.error),
              ),
            ),
            const SizedBox(height: 10),
            TvPinPad(
              value: value,
              onChanged: busy ? (_) {} : onChanged,
              onSubmit: busy ? () {} : onSubmit,
            ),
          ],
        ),
      ),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        TextButton(onPressed: onCancel, child: Text(context.loc.cancel)),
      ],
    );
  }
}
