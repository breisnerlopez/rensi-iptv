import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/legal/rensi_licenses.dart';
import 'package:rensi_iptv/screens/about/license_text_screen.dart';

/// Todos los programas que lleva la app; OK abre sus textos. Sustituye a
/// `showLicensePage`, que con un mando no se puede leer.
class LicensesScreen extends StatefulWidget {
  const LicensesScreen({super.key, this.load = loadLicenses});

  final Future<List<LicensedPackage>> Function() load;

  @override
  State<LicensesScreen> createState() => _LicensesScreenState();
}

class _LicensesScreenState extends State<LicensesScreen> {
  late Future<List<LicensedPackage>> _packages = widget.load();

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final m = RensiMetrics.of(context);
    return RensiScreen(
      appBar: m.isTv ? null : AppBar(title: Text(loc.mar_licenses)),
      child: Builder(
        builder: (context) {
          final c = RensiColors.of(context);
          final t = RensiType.of(context);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (m.isTv)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    m.marginH + m.rowPadding,
                    m.marginV,
                    m.marginH,
                    RensiSpace.s3,
                  ),
                  child: Text(
                    loc.mar_licenses,
                    style: t.title.copyWith(color: c.text),
                  ),
                ),
              Expanded(
                child: FutureBuilder<List<LicensedPackage>>(
                  future: _packages,
                  builder: (context, snap) {
                    if (snap.hasError) {
                      return RensiStateView.error(
                        message: loc.mar_licenses_error,
                        onAction: () {
                          final again = widget.load();
                          setState(() {
                            _packages = again;
                          });
                        },
                      );
                    }
                    final list = snap.data;
                    if (list == null) {
                      // Se enfoca para que ATRÁS funcione mientras carga.
                      return Focus(
                        autofocus: true,
                        child: Center(
                          child: Semantics(
                            label: loc.mar_licenses,
                            child: const RensiLoadingDots(),
                          ),
                        ),
                      );
                    }
                    return ListView.builder(
                      padding: EdgeInsets.fromLTRB(
                        m.isTv ? m.marginH : 0,
                        0,
                        m.isTv ? m.marginH : 0,
                        m.marginV,
                      ),
                      itemCount: list.length,
                      itemBuilder: (context, i) => RensiListRow(
                        key: ValueKey('f:licencias:${list[i].name}'),
                        title: list[i].name,
                        value: loc.mar_license_count(list[i].entries.length),
                        chevron: true,
                        autofocus: i == 0,
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => LicenseTextScreen(package: list[i]),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
