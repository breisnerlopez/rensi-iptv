import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

/// Pide el PIN antes de enseñar Ajustes, si el control parental los protege.
///
/// Una vez dentro no se vuelve a pedir hasta salir de la sección o de la app:
/// que venza el plazo a mitad de un cambio no debe tirar lo que se hacía.
class SettingsGate extends StatefulWidget {
  const SettingsGate({super.key, required this.child});

  final Widget child;

  @override
  State<SettingsGate> createState() => _SettingsGateState();
}

class _SettingsGateState extends State<SettingsGate>
    with WidgetsBindingObserver {
  bool? _locked;
  bool _hasFocus = false;
  final _node = FocusNode(
      debugLabel: 'ajustes:puerta', canRequestFocus: false, skipTraversal: true);

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_claimFocus);
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_claimFocus);
    _node.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    var locked = false;
    try {
      locked = await ParentalService.instance.asksFor(ParentalScope.settings);
    } catch (_) {
      // Sin almacenamiento seguro no hay PIN con el que comparar.
    }
    if (!mounted || locked == _locked) return;
    setState(() => _locked = locked);
    WidgetsBinding.instance.addPostFrameCallback((_) => _claimFocus());
  }

  /// El botón del PIN no lleva `autofocus`: al bloquearse Ajustes mientras se
  /// está en el raíl, le quitaría el foco. Se enfoca cuando se lo dan al ámbito.
  void _claimFocus() {
    if (!mounted || _locked != true || _node.context == null) return;
    if (_node.nearestScope?.hasPrimaryFocus != true) return;
    _node.traversalDescendants.firstOrNull?.requestFocus();
  }

  void _onFocus(bool focused) {
    _hasFocus = focused;
    if (focused) return;
    // Al raíl, no a un diálogo o a una subpantalla: eso es seguir aquí.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _hasFocus) return;
      if (ModalRoute.of(context)?.isCurrent ?? true) _check();
    });
  }

  Future<void> _ask() async {
    if (await showParentalPinDialog(context) && mounted) {
      setState(() => _locked = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return Focus(
      focusNode: _node,
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: ResponsiveHelper.isTenFoot(context) ? _onFocus : null,
      child: switch (_locked) {
        null => const RensiScreen(child: SizedBox.expand()),
        false => widget.child,
        true => RensiScreen(
            child: SafeArea(
              child: RensiStateView.empty(
                icon: RensiIcons.lock,
                title: loc.aju_settings_locked,
                message: loc.aju_settings_locked_body,
                actionLabel: loc.aju_enter_pin,
                onAction: _ask,
                autofocus: false,
              ),
            ),
          ),
      },
    );
  }
}
