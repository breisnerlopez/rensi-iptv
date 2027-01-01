import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

/// Mantiene la [ParentalVisit] mientras se ve «Control parental»: acaba al
/// cambiar de sección, al taparla otra pantalla o al dejar la app.
class ParentalVisitScope extends StatefulWidget {
  const ParentalVisitScope({super.key, required this.child});

  final Widget child;

  static ParentalVisit? of(BuildContext context) =>
      context.findAncestorStateOfType<_ParentalVisitScopeState>()?._visit;

  /// El PIN actual, salvo que ya se haya dado en esta visita.
  static Future<bool> confirm(BuildContext context) async {
    final visit = of(context);
    if (visit?.use() ?? false) return true;
    final since = visit?.stamp;
    if (!await confirmParentalPin(context)) return false;
    if (since != null) await visit!.open(since);
    return true;
  }

  @override
  State<ParentalVisitScope> createState() => _ParentalVisitScopeState();
}

class _ParentalVisitScopeState extends State<ParentalVisitScope>
    with WidgetsBindingObserver {
  final _visit = ParentalVisit();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Ajustes sigue montado detrás de las demás secciones.
    if (!TickerMode.of(context)) _visit.end();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _visit.end();
  }

  @override
  void dispose() {
    _visit.end();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
