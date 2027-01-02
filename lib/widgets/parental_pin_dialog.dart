import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/commands/tv_only_prompts.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/dispose_with_dialog.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';
import 'package:rensi_iptv/widgets/tv/tv_pin_pad.dart';

/// Shortest PIN accepted when creating one.
const int parentalPinMinLength = 4;

/// Prompts for the parental PIN to open locked content. Returns true when it is
/// already unlocked, when no PIN is set (nothing to gate), or when the entered
/// PIN verifies; false if cancelled.
///
/// With [always] the grace period does not count: it is for what would undo the
/// protection itself (see [confirmParentalPin]).
Future<bool> showParentalPinDialog(BuildContext context,
    {bool always = false}) async {
  final svc = ParentalService.instance;
  if (svc.isUnlocked && !always) return true;
  if (!await svc.hasPin()) return true; // can't gate without a PIN set
  if (!context.mounted) return false;
  // El PIN solo se teclea delante de la TV, lo pida quien lo pida: el mando
  // del móvil no lo escribe, no lo acepta ni cierra la pregunta.
  final prompt = TvOnlyPrompts.enter('PIN parental');
  try {
    final ok = await showDialog<bool>(
      context: context,
      // Se abre sobre el Inicio y las listas, que se rehacen: el foco es suyo.
      builder: (_) => const RensiModalFocus(child: _ParentalPinDialog()),
    );
    return ok ?? false;
  } finally {
    TvOnlyPrompts.leave(prompt);
  }
}

/// Asks for the CURRENT PIN even within the grace period: changing or removing
/// it, what it protects, or the locks. Whoever finds the TV unlocked must not
/// be able to take the protection away.
Future<bool> confirmParentalPin(BuildContext context) =>
    showParentalPinDialog(context, always: true);

/// To be called before `BackupService.importBackupBytes`, `undoLastRestore` or
/// going back to an earlier version: those replace the PIN.
Future<bool> parentalAllowsRestore(BuildContext context) async {
  if (!await confirmParentalPin(context)) return false;
  ParentalService.instance.allowRestore();
  return true;
}

/// True when [scope] may be opened: it is not protected, or the PIN was given.
Future<bool> parentalAllows(BuildContext context, ParentalScope scope) async {
  if (!await ParentalService.instance.asksFor(scope)) return true;
  if (!context.mounted) return false;
  return showParentalPinDialog(context);
}

class _ParentalPinDialog extends StatefulWidget {
  const _ParentalPinDialog();

  @override
  State<_ParentalPinDialog> createState() => _ParentalPinDialogState();
}

class _ParentalPinDialogState extends State<_ParentalPinDialog>
    with ParentalPinEntry {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  void onPinAccepted() => Navigator.of(context).pop(true);

  Future<void> _submit() async {
    if (_controller.text.isEmpty) return;
    if (!await submitPin(_controller.text.trim()) && mounted) {
      setState(_controller.clear);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    if (ResponsiveHelper.isTenFoot(context)) {
      return _TvPinDialog(
        title: loc.parental_control,
        message: pinPrompt(loc),
        error: pinError(loc),
        value: _controller.text,
        busy: pinBusy,
        working: pinChecking,
        onChanged: (v) => setState(() {
          clearPinError();
          _controller.text = v;
        }),
        onSubmit: _submit,
        onCancel: () => Navigator.of(context).pop(false),
      );
    }
    return AlertDialog(
      title: Text(loc.parental_control),
      content: TvFieldTraversal(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              readOnly: pinChecking,
              obscureText: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: pinPrompt(loc),
                errorText: pinError(loc),
              ),
            ),
            const SizedBox(height: 8),
            PinProgress(visible: pinChecking),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(loc.cancel),
        ),
        FilledButton(
          onPressed: pinBusy ? null : _submit,
          child: Text(loc.confirm),
        ),
      ],
    );
  }
}

/// Checking a PIN, shared by the dialog and the full-screen lock: what went
/// wrong, and the countdown after too many attempts.
mixin ParentalPinEntry<T extends StatefulWidget> on State<T> {
  bool _wrong = false;
  bool _checking = false;
  int _wait = 0;
  Timer? _ticker;

  bool get pinBusy => _checking || _wait > 0;

  /// The PIN is being derived: say so, it takes a moment on a slow TV.
  bool get pinChecking => _checking;

  String pinPrompt(AppLocalizations loc) =>
      _checking ? loc.seg_pin_checking : loc.parental_enter_pin;

  void onPinAccepted();

  String? pinError(AppLocalizations loc) => _wait > 0
      ? loc.foc_pin_wait(_wait)
      : (_wrong ? loc.parental_wrong_pin : null);

  void clearPinError() => _wrong = false;

  @override
  void initState() {
    super.initState();
    _showWait(); // a block outlives the screen that caused it
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<bool> submitPin(String pin) async {
    if (pinBusy) return false;
    setState(() {
      _checking = true;
      _wrong = false;
    });
    final service = ParentalService.instance;
    final route = ModalRoute.of(context);
    final locks = service.locks;
    // Closed while it was checking (the closing animation still has it
    // mounted), covered by another screen (closing would take that one), or
    // left and locked again: the answer no longer matters.
    bool cancelled() =>
        !mounted ||
        service.locks != locks ||
        (route != null && !route.isCurrent);
    var ok = false;
    try {
      ok = await service.verifyPin(pin, cancelled: cancelled);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
    if (cancelled()) return false;
    setState(() => _wrong = !ok);
    if (ok) {
      onPinAccepted();
    } else {
      await _showWait();
    }
    return ok;
  }

  Future<void> _showWait() async {
    final left = await ParentalService.instance.blockedFor();
    if (!mounted || left == Duration.zero) return;
    setState(() => _wait = (left.inMilliseconds / 1000).ceil());
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() {
        _wait--;
        if (_wait <= 0) {
          _wrong = false;
          timer.cancel();
        }
      });
    });
  }
}

/// Asks for a new PIN twice. Returns it, or null when cancelled.
///
/// Solo delante de la TV: quien maneja la pantalla desde fuera no pone ni
/// cambia el PIN (dejaría fuera al dueño).
Future<String?> showNewParentalPinDialog(BuildContext context) async {
  final prompt = TvOnlyPrompts.enter('PIN parental nuevo');
  try {
    return await _askNewParentalPin(context);
  } finally {
    TvOnlyPrompts.leave(prompt);
  }
}

Future<String?> _askNewParentalPin(BuildContext context) {
  if (ResponsiveHelper.isTenFoot(context)) {
    return showDialog<String>(
      context: context,
      builder: (_) => const RensiModalFocus(child: _TvNewPinDialog()),
    );
  }
  final first = TextEditingController();
  final second = TextEditingController();
  String? error;
  return showDialog<String>(
    context: context,
    builder: (ctx) => RensiModalFocus(
        child: DisposeWithDialog(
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
                  prefixIcon: Icon(RensiIcons.lock, color: color),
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
    )),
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
  final _firstKey = FocusNode(debugLabel: 'pin:1');

  @override
  void dispose() {
    _firstKey.dispose();
    super.dispose();
  }

  void _submit() {
    final loc = context.loc;
    if (_chosen == null) {
      if (_value.length < parentalPinMinLength) {
        setState(() => _error = loc.foc_pin_too_short(parentalPinMinLength));
        return;
      }
      setState(() {
        _chosen = _value;
        _value = '';
        _error = null;
      });
      _firstKey.requestFocus();
    } else if (_value.isEmpty) {
      return; // un OK de más en ✓ no tira lo elegido
    } else if (_value == _chosen) {
      Navigator.of(context).pop(_value);
    } else {
      setState(() {
        _chosen = null;
        _value = '';
        _error = loc.foc_pin_mismatch;
      });
      _firstKey.requestFocus();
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
      firstKey: _firstKey,
      onChanged: (v) => setState(() {
        _value = v;
        _error = null;
      }),
      onSubmit: _submit,
      onCancel: () => Navigator.of(context).pop(),
    );
  }
}

/// A PIN is being checked. Takes the same room when it is not.
class PinProgress extends StatelessWidget {
  const PinProgress({super.key, required this.visible});

  final bool visible;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 160,
        height: 4,
        child: visible ? const LinearProgressIndicator() : null,
      );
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
    this.working = false,
    this.firstKey,
  });

  final String title;
  final String message;
  final String value;
  final String? error;
  final bool busy;

  /// Shows that it is checking; [busy] is also the wait after failing.
  final bool working;
  final FocusNode? firstKey;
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
            const SizedBox(height: 3),
            PinProgress(visible: working),
            const SizedBox(height: 3),
            TvPinPad(
              value: value,
              firstKey: firstKey,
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
