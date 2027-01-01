// Pestaña Escribir: el teclado del móvil escribe en el campo que tiene el foco
// en la TV, letra a letra. Si la TV no tiene ningún campo abierto, lo dice y
// ofrece buscar.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';

import '../../controllers/companion_controller.dart';
import '../../controllers/companion_models.dart';
import '../../l10n/localization_extension.dart';
import '../../services/commands/areas/companion_commands.dart';
import 'companion_parts.dart';
import 'companion_texts.dart';
import '../../widgets/tv/tv_field_traversal.dart';

class CompanionWriteTab extends StatefulWidget {
  const CompanionWriteTab(
    this.controller, {
    super.key,
    required this.onGoSearch,
    this.active = true,
  });
  final CompanionController controller;
  final VoidCallback onGoSearch;

  /// Es la pestaña que se ve: solo entonces abre el teclado.
  final bool active;

  @override
  State<CompanionWriteTab> createState() => _CompanionWriteTabState();
}

class _CompanionWriteTabState extends State<CompanionWriteTab> {
  final _text = TextEditingController();
  final _focus = FocusNode(debugLabel: 'companion:write');
  int _revision = -1;
  bool _reveal = false;
  bool _submitting = false;

  CompanionController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.addListener(_onChange);
    _sync(force: true);
  }

  @override
  void didUpdateWidget(CompanionWriteTab old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active && c.text != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.active) _focus.requestFocus();
      });
    } else if (!widget.active && old.active) {
      _focus.unfocus();
    }
  }

  void _onChange() {
    if (!mounted) return;
    _sync();
    setState(() {});
  }

  /// Lo que se escribió EN LA TV (con su mando) pasa al campo del móvil; lo
  /// que se está escribiendo aquí no se pisa.
  void _sync({bool force = false}) {
    if (c.textRevision == _revision && !force) return;
    _revision = c.textRevision;
    final field = c.text;
    if (field == null) {
      _text.clear();
      _reveal = false;
      return;
    }
    if (c.typingPending) return;
    if (!field.echo) {
      // De una clave (o de un campo que la TV no cuenta) no vuelve el
      // contenido: se empieza de cero y no se pisa lo que se escribe aquí.
      if (force) _text.clear();
      return;
    }
    if (_text.text != field.value) {
      _text.value = TextEditingValue(
        text: field.value,
        selection: TextSelection.collapsed(offset: field.value.length),
      );
    }
  }

  @override
  void dispose() {
    c.removeListener(_onChange);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _set(String value) {
    _text.value = TextEditingValue(
        text: value, selection: TextSelection.collapsed(offset: value.length));
    c.type(value);
    setState(() {});
  }

  Future<void> _paste() async {
    final loc = context.loc;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = (data?.text ?? '').replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    if (text.isEmpty) {
      return companionSay(context, loc.mtv_write_paste_empty, error: true);
    }
    final max = c.text?.maxLength;
    _set(max != null && max > 0 && text.length > max
        ? text.substring(0, max)
        : text);
    companionSay(context, loc.mtv_write_pasted);
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final loc = context.loc;
    setState(() => _submitting = true);
    final r = await c.submitText();
    if (!mounted) return;
    setState(() => _submitting = false);
    companionSay(
        context, r.ok
            ? loc.mtv_write_submitted
            : companionError(loc, r.error, forKey: true),
        error: !r.ok);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final field = c.text;
    if (!c.textKnown) return CompanionBusy(loc.mtv_tracks_loading);
    if (field == null) {
      return CompanionState(
        key: const ValueKey('companion:write:none'),
        icon: RensiIcons.keyboard,
        title: loc.mtv_write_no_field_title,
        message: loc.mtv_write_no_field,
        action: loc.mtv_go_search,
        onAction: widget.onGoSearch,
      );
    }
    return _editor(context, field);
  }

  Widget _editor(BuildContext context, TvTextField field) {
    final loc = context.loc;
    final colors = RensiColors.of(context);
    final t = RensiType.of(context);
    final error = c.typeError;
    final waiting = error == CompanionLocal.unreachable ||
        error == CompanionLocal.timeout;
    // Direcciones, números y claves se leen de izquierda a derecha en
    // cualquier idioma.
    final ltr = field.secret ||
        field.kind == RemoteTextKind.url ||
        field.kind == RemoteTextKind.number;
    Widget input = TvFieldTraversal(child: TextField(
      key: const ValueKey('companion:write:field'),
      controller: _text,
      focusNode: _focus,
      autofocus: widget.active,
      obscureText: field.secret && !_reveal,
      autocorrect: !field.secret && field.kind == RemoteTextKind.text,
      enableSuggestions: !field.secret,
      maxLength: field.maxLength,
      minLines: 1,
      maxLines: field.secret ? 1 : 4,
      keyboardType: switch (field.kind) {
        RemoteTextKind.number => TextInputType.number,
        RemoteTextKind.url => TextInputType.url,
        _ => field.secret ? TextInputType.visiblePassword : TextInputType.text,
      },
      textInputAction: field.kind == RemoteTextKind.search
          ? TextInputAction.search
          : TextInputAction.done,
      inputFormatters: [
        FilteringTextInputFormatter.deny(RegExp(r'[\r\n]')),
      ],
      style: t.bodyLarge.copyWith(color: colors.text),
      decoration: InputDecoration(
        labelText: field.label.isEmpty ? loc.mtv_tab_write : field.label,
        hintText: loc.mtv_write_hint,
        border: const OutlineInputBorder(),
        counterText: field.maxLength == null ? '' : null,
        suffixIcon: field.secret
            ? IconButton(
                tooltip: _reveal ? loc.mtv_write_hide : loc.mtv_write_show,
                icon: Icon(_reveal ? RensiIcons.hide : RensiIcons.show),
                onPressed: () => setState(() => _reveal = !_reveal),
              )
            : null,
      ),
      onChanged: (v) {
        c.type(v);
        setState(() {});
      },
      onSubmitted: (_) => field.canSubmit ? _submit() : null,
    ));
    if (ltr) {
      input = Directionality(textDirection: TextDirection.ltr, child: input);
    }
    return ListView(
      padding: const EdgeInsets.all(RensiSpace.s4),
      children: [
        Text(
          field.label.isEmpty
              ? loc.mtv_write_field_plain
              : loc.mtv_write_field(field.label),
          style: t.caption.copyWith(color: colors.text2),
        ),
        const SizedBox(height: RensiSpace.s3),
        input,
        if (field.secret || !field.echo) ...[
          const SizedBox(height: RensiSpace.s2),
          Text(field.secret ? loc.mtv_write_secret : loc.mtv_write_blind,
              key: const ValueKey('companion:write:blind'),
              style: t.caption.copyWith(color: colors.text2)),
        ],
        if (error != null) ...[
          const SizedBox(height: RensiSpace.s2),
          Semantics(
            liveRegion: true,
            child: Text(
              waiting
                  ? loc.mtv_write_waiting
                  : companionError(loc, error, forKey: true),
              key: const ValueKey('companion:write:error'),
              style: t.caption.copyWith(color: colors.errorText),
            ),
          ),
        ],
        const SizedBox(height: RensiSpace.s4),
        if (field.canSubmit)
          FilledButton.icon(
            key: const ValueKey('companion:write:submit'),
            style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(kCompanionTap)),
            onPressed: _submitting ? null : _submit,
            icon: Icon(field.kind == RemoteTextKind.search
                ? RensiIcons.search
                : RensiIcons.check),
            label: Text(loc.mtv_write_submit, textAlign: TextAlign.center),
          ),
        const SizedBox(height: RensiSpace.s2),
        Wrap(
          spacing: RensiSpace.s2,
          runSpacing: RensiSpace.s2,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('companion:write:paste'),
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, kCompanionTap)),
              onPressed: _paste,
              icon: const Icon(RensiIcons.paste),
              label: Text(loc.mtv_write_paste),
            ),
            OutlinedButton.icon(
              key: const ValueKey('companion:write:clear'),
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, kCompanionTap)),
              onPressed: _text.text.isEmpty ? null : () => _set(''),
              icon: const Icon(RensiIcons.backspace),
              label: Text(loc.mtv_write_clear),
            ),
          ],
        ),
      ],
    );
  }
}
