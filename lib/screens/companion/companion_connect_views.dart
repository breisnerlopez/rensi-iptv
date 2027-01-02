// Antes de poder manejar la TV: elegirla, escribir su código, y cada motivo
// por el que no se puede (con su salida).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';

import '../../controllers/companion_controller.dart';
import '../../l10n/localization_extension.dart';
import '../../services/cast/cast_sender_channel.dart' show CastDevice;
import 'companion_parts.dart';
import '../../widgets/tv/tv_field_traversal.dart';

String _name(BuildContext context, CompanionController c) =>
    c.tvName.isEmpty ? context.loc.mtv_unknown_tv : c.tvName;

/// La lista de TV encontradas.
class CompanionTvList extends StatelessWidget {
  const CompanionTvList(this.controller, {super.key});
  final CompanionController controller;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final tvs = controller.tvs;
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: RensiSpace.s4),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: RensiSpace.s4, vertical: RensiSpace.s2),
          child: Semantics(
            header: true,
            child: Text(loc.mtv_choose_title,
                style: t.heading.copyWith(color: c.text)),
          ),
        ),
        for (final (i, tv) in tvs.indexed) _TvRow(controller, tv, index: i),
        const SizedBox(height: RensiSpace.s4),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: RensiSpace.s4),
          child: OutlinedButton.icon(
            key: const ValueKey('companion:search-again'),
            style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(kCompanionTap)),
            onPressed: controller.search,
            icon: const Icon(RensiIcons.refresh),
            label: Text(loc.mtv_search_again, textAlign: TextAlign.center),
          ),
        ),
        const SizedBox(height: RensiSpace.s2),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: RensiSpace.s4),
          child: TextButton(
            key: const ValueKey('companion:not-listed'),
            style: TextButton.styleFrom(
                minimumSize: const Size.fromHeight(kCompanionTap)),
            onPressed: () => showCompanionAddress(context, controller),
            child: Text(loc.cst_not_listed, textAlign: TextAlign.center),
          ),
        ),
      ],
    );
  }
}

class _TvRow extends StatelessWidget {
  const _TvRow(this.controller, this.tv, {required this.index});
  final CompanionController controller;
  final CastDevice tv;
  final int index;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final name = tv.name.isEmpty ? loc.mtv_unknown_tv : tv.name;
    final known = controller.isTrusted(tv);
    return Semantics(
      button: true,
      child: InkWell(
        key: ValueKey('companion:tv:$index'),
        onTap: () => controller.choose(tv),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: RensiSpace.s4, vertical: RensiSpace.s3),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: Icon(known ? RensiIcons.castOn : RensiIcons.cast,
                      color: known ? c.accentText : c.text2),
                ),
                const SizedBox(width: RensiSpace.s4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: t.bodyStrong.copyWith(color: c.text)),
                      Text(known ? loc.mtv_tv_known : loc.mtv_tv_new,
                          style: t.caption.copyWith(color: c.text2)),
                    ],
                  ),
                ),
                ExcludeSemantics(
                  child: Icon(RensiIcons.chevronEnd, color: c.text3),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// «No veo mi TV»: los mismos pasos y el mismo campo que «Enviar a la TV»,
/// para escribir la dirección que la TV enseña en Ajustes cuando la búsqueda
/// por la red no la encuentra.
Future<void> showCompanionAddress(
        BuildContext context, CompanionController controller) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _AddressSheet(controller),
    );

class _AddressSheet extends StatefulWidget {
  const _AddressSheet(this.controller);
  final CompanionController controller;

  @override
  State<_AddressSheet> createState() => _AddressSheetState();
}

class _AddressSheetState extends State<_AddressSheet> {
  final _text = TextEditingController();
  bool _bad = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _connect() {
    if (widget.controller.chooseAddress(_text.text)) {
      Navigator.of(context).pop();
    } else {
      setState(() => _bad = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final steps = [
      loc.cst_help_open,
      loc.cst_help_wifi,
      loc.cst_help_guest,
      loc.cst_help_address,
    ];
    return SingleChildScrollView(
      key: const ValueKey('companion:address-sheet'),
      // Con el teclado abierto el campo y el botón siguen a la vista.
      padding: EdgeInsets.fromLTRB(RensiSpace.s5, RensiSpace.s5, RensiSpace.s5,
          RensiSpace.s5 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(loc.cst_not_listed,
                style: t.heading.copyWith(color: c.text)),
          ),
          const SizedBox(height: RensiSpace.s3),
          for (final (i, step) in steps.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: RensiSpace.s2),
              child: Text('${i + 1}. $step',
                  style: t.body.copyWith(color: c.text2)),
            ),
          const SizedBox(height: RensiSpace.s2),
          // Una dirección se escribe igual en todos los idiomas.
          Directionality(
            textDirection: TextDirection.ltr,
            child: TvFieldTraversal(child: TextField(
              key: const ValueKey('companion:address'),
              controller: _text,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: loc.cst_enter_address,
                hintText: '192.168.1.50',
                errorText: _bad ? loc.cst_address_invalid : null,
                errorMaxLines: 3,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) {
                if (_bad) setState(() => _bad = false);
              },
              onSubmitted: (_) => _connect(),
            )),
          ),
          if (_bad)
            // El error del campo ya se ve; esto lo anuncia al lector.
            Semantics(
              liveRegion: true,
              label: loc.cst_address_invalid,
              child: const SizedBox(height: 1),
            ),
          const SizedBox(height: RensiSpace.s4),
          FilledButton(
            key: const ValueKey('companion:address-connect'),
            style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(kCompanionTap)),
            onPressed: _connect,
            child: Text(loc.cst_connect, textAlign: TextAlign.center),
          ),
          const SizedBox(height: RensiSpace.s2),
          TextButton(
            key: const ValueKey('companion:address-cancel'),
            style: TextButton.styleFrom(
                minimumSize: const Size.fromHeight(kCompanionTap)),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(loc.mtv_cancel, textAlign: TextAlign.center),
          ),
        ],
      ),
    );
  }
}

/// El código de 6 cifras que enseña la TV.
class CompanionPinView extends StatefulWidget {
  const CompanionPinView(this.controller, {super.key});
  final CompanionController controller;

  @override
  State<CompanionPinView> createState() => _CompanionPinViewState();
}

class _CompanionPinViewState extends State<CompanionPinView> {
  final _text = TextEditingController();
  final _focus = FocusNode(debugLabel: 'companion:pin');
  bool _sawWrong = false;

  CompanionController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.addListener(_onChange);
    _sawWrong = c.wrongPin;
  }

  void _onChange() {
    if (!mounted) return;
    if (c.wrongPin && !_sawWrong) {
      // Código equivocado: se vacía y vuelve el foco para escribir otro.
      _text.clear();
      _focus.requestFocus();
    }
    _sawWrong = c.wrongPin;
  }

  @override
  void dispose() {
    c.removeListener(_onChange);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    if (_text.text.length == 6) c.submitPin(_text.text);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final colors = RensiColors.of(context);
    final t = RensiType.of(context);
    final name = _name(context, c);
    final help = c.moving
        ? loc.mtv_pin_move(name)
        : c.forgotten
            ? loc.mtv_pin_forgotten(name)
            : loc.mtv_pin_help(name);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(RensiSpace.s5),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(loc.mtv_pin_title,
                    textAlign: TextAlign.center,
                    style: t.heading.copyWith(color: colors.text)),
              ),
              const SizedBox(height: RensiSpace.s2),
              Text(help,
                  textAlign: TextAlign.center,
                  style: t.body.copyWith(color: colors.text2)),
              const SizedBox(height: RensiSpace.s5),
              // Un código se lee igual en todos los idiomas: de izquierda a
              // derecha.
              Directionality(
                textDirection: TextDirection.ltr,
                child: TvFieldTraversal(child: TextField(
                  key: const ValueKey('companion:pin'),
                  controller: _text,
                  focusNode: _focus,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  autocorrect: false,
                  enableSuggestions: false,
                  maxLength: 6,
                  textAlign: TextAlign.center,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  style: t.title.copyWith(
                      color: colors.text,
                      letterSpacing: 6,
                      fontFeatures: const [FontFeature.tabularFigures()]),
                  decoration: InputDecoration(
                    labelText: loc.mtv_pin_label,
                    counterText: '',
                    border: const OutlineInputBorder(),
                    errorText: c.wrongPin ? loc.mtv_pin_wrong : null,
                    errorMaxLines: 3,
                  ),
                  onChanged: (v) {
                    setState(() {});
                    if (v.length == 6) _submit();
                  },
                  onSubmitted: (_) => _submit(),
                )),
              ),
              if (c.wrongPin)
                // El error del campo ya se ve; esto lo anuncia al lector.
                Semantics(
                  liveRegion: true,
                  label: loc.mtv_pin_wrong,
                  child: const SizedBox(height: 1),
                ),
              const SizedBox(height: RensiSpace.s4),
              FilledButton(
                key: const ValueKey('companion:pin-connect'),
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(kCompanionTap)),
                onPressed: _text.text.length == 6 ? _submit : null,
                child: Text(loc.mtv_pin_connect),
              ),
              const SizedBox(height: RensiSpace.s2),
              TextButton(
                key: const ValueKey('companion:pin-cancel'),
                style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(kCompanionTap)),
                onPressed: c.moving ? c.cancelMove : c.search,
                child: Text(c.moving ? loc.mtv_cancel : loc.mtv_other_tv,
                    textAlign: TextAlign.center),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Por qué no se puede manejar la TV ahora, y qué hacer.
class CompanionProblemView extends StatelessWidget {
  const CompanionProblemView(this.controller, {super.key});
  final CompanionController controller;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = controller;
    final name = _name(context, c);
    final several = c.tvs.length > 1;
    return switch (c.problem ?? CompanionProblem.noTv) {
      CompanionProblem.noTv => CompanionState(
          key: const ValueKey('companion:problem:noTv'),
          icon: RensiIcons.cast,
          isError: true,
          title: loc.mtv_no_tv_title,
          message: loc.mtv_no_tv,
          detail: loc.mtv_no_tv_help,
          action: loc.mtv_retry,
          onAction: c.search,
          // La búsqueda por la red falla en algunas wifis: queda escribir la
          // dirección que enseña la TV, como en «Enviar a la TV».
          secondary: loc.cst_not_listed,
          onSecondary: () => showCompanionAddress(context, c),
        ),
      CompanionProblem.noWifi => CompanionState(
          key: const ValueKey('companion:problem:noWifi'),
          icon: RensiIcons.offline,
          isError: true,
          title: loc.mtv_no_wifi_title,
          message: loc.mtv_no_wifi,
          action: loc.mtv_retry,
          onAction: c.retry,
        ),
      CompanionProblem.unreachable => CompanionState(
          key: const ValueKey('companion:problem:unreachable'),
          icon: RensiIcons.offline,
          isError: true,
          title: loc.mtv_unreachable_title,
          message: loc.mtv_unreachable(name),
          action: loc.mtv_retry,
          onAction: c.retry,
          secondary: loc.mtv_other_tv,
          onSecondary: c.search,
        ),
      CompanionProblem.outdated => CompanionState(
          key: const ValueKey('companion:problem:outdated'),
          icon: RensiIcons.info,
          isError: true,
          title: loc.mtv_outdated_title,
          message: loc.mtv_outdated(name),
          action: loc.mtv_retry,
          onAction: c.retry,
          secondary: several ? loc.mtv_other_tv : null,
          onSecondary: several ? c.search : null,
        ),
      CompanionProblem.denied => CompanionState(
          key: const ValueKey('companion:problem:denied'),
          icon: RensiIcons.lock,
          isError: true,
          title: loc.mtv_denied_title,
          message: loc.mtv_denied(name),
          action: loc.mtv_retry,
          onAction: c.retry,
          secondary: several ? loc.mtv_other_tv : null,
          onSecondary: several ? c.search : null,
        ),
      CompanionProblem.off => CompanionState(
          key: const ValueKey('companion:problem:off'),
          icon: RensiIcons.settings,
          isError: true,
          title: loc.mtv_off_title,
          message: loc.mtv_off(name),
          action: loc.mtv_retry,
          onAction: c.retry,
          secondary: several ? loc.mtv_other_tv : null,
          onSecondary: several ? c.search : null,
        ),
    };
  }
}
