import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/drive_connect.dart' show DriveQr;
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/groups/group_code_keyboard.dart';
import 'package:rensi_iptv/screens/groups/group_fields.dart';
import 'package:rensi_iptv/screens/groups/group_join_page.dart';
import 'package:rensi_iptv/screens/groups/group_links.dart';
import 'package:rensi_iptv/screens/groups/group_ui.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_crypto.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';

/// «Unirme con un código». Devuelve `true` al entrar en el grupo.
///
/// En el teléfono: el enlace de invitación la abre ya rellena ([initialCode])
/// y «Pegar» acepta el enlace, el mensaje entero o el código. En la TV: un
/// teclado propio de 32 teclas y, si la app publica la página local
/// ([GroupJoinPage]), un QR para mandar el código desde el teléfono sin
/// escribir nada con el mando.
class GroupJoinScreen extends StatefulWidget {
  const GroupJoinScreen({
    super.key,
    required this.service,
    this.initialCode,
    this.initialNick,
    this.page,
    this.readClipboard,
  });

  final GroupService service;

  /// Lo que traía el enlace: un código, o el enlace entero.
  final String? initialCode;

  /// El nombre que se propone; por defecto, el modelo del aparato.
  final String? initialNick;

  /// Por defecto, [GroupJoinPage.current].
  final GroupJoinPage? page;

  /// Sustituible en los tests; por defecto, el portapapeles del sistema.
  final Future<String?> Function()? readClipboard;

  /// Lo que quedó escrito al salir con ATRÁS, para no perderlo. Solo en
  /// memoria, y poco tiempo: el código es un secreto.
  static ({String code, DateTime at})? _draft;
  static const _draftLife = Duration(minutes: 10);

  @visibleForTesting
  static void forgetDraft() => _draft = null;

  @override
  State<GroupJoinScreen> createState() => _GroupJoinScreenState();
}

enum _Stage { code, confirm, busy }

class _GroupJoinScreenState extends State<GroupJoinScreen> {
  String _code = '';
  final _codeField = TextEditingController();
  final _nick = TextEditingController();
  final _firstKey = FocusNode(debugLabel: 'grupo-teclado');
  final _joinButton = FocusNode(debugLabel: 'grupo-unirme');
  _Stage _stage = _Stage.code;
  GroupError? _error;

  /// El aviso de que lo pegado no traía ningún código.
  bool _nothingPasted = false;
  bool _tv = false;
  GroupJoinPageSession? _session;
  Timer? _renew;
  bool _publishing = false, _started = false, _nickReady = false;
  bool _republish = false;
  bool _share = true;

  bool get _complete => _code.length == GroupCode.length;

  @override
  void initState() {
    super.initState();
    final given = widget.initialCode;
    final draft = GroupJoinScreen._draft;
    if (given != null && given.isNotEmpty) {
      _code = GroupInviteLinks.codeIn(given) ?? '';
    } else if (draft != null &&
        DateTime.now().difference(draft.at) < GroupJoinScreen._draftLife) {
      _code = draft.code;
    }
    _codeField.text = GroupCode.format(_code);
    if (_complete) _stage = _Stage.confirm;
    _nick.text = clipGroupText(widget.initialNick ?? '', GroupService.maxNick);
    _nickReady = widget.initialNick != null;
    if (!_nickReady) unawaited(_proposeNick());
  }

  /// El nombre propuesto llega antes de pintar: «Unirme» nace ya pulsable.
  Future<void> _proposeNick() async {
    final name = await defaultGroupNick();
    if (!mounted) return;
    setState(() {
      if (_nick.text.isEmpty) _nick.text = name;
      _nickReady = true;
    });
    unawaited(_publish());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tv = RensiMetrics.of(context).isTv;
    if (!_started) {
      _started = true;
      unawaited(_publish());
    }
  }

  @override
  void dispose() {
    GroupJoinScreen._draft = _code.isEmpty || widget.service.hasGroup
        ? null
        : (code: _code, at: DateTime.now());
    _renew?.cancel();
    unawaited(_session?.close());
    _codeField.dispose();
    _nick.dispose();
    _firstKey.dispose();
    _joinButton.dispose();
    super.dispose();
  }

  // ── La página local: el teléfono mete a la TV ─────────────────────────────

  Future<void> _publish() async {
    final page = widget.page ?? GroupJoinPage.current;
    if (page == null || !_tv || _publishing || !_nickReady) return;
    if (_session != null || !mounted) return;
    _publishing = true;
    final l = context.loc;
    final texts = GroupJoinPageTexts(
      language: Localizations.localeOf(context).languageCode,
      rtl: Directionality.of(context) == TextDirection.rtl,
      title: l.grupos_join_title,
      intro: l.grupos_page_intro,
      codeLabel: l.grupos_page_code_label,
      nickLabel: l.grupos_nick_label,
      nick: _nick.text,
      shareLabel: l.grupos_share_toggle,
      share: _share,
      privacy: [
        l.grupos_privacy_seen,
        l.grupos_privacy_never,
        l.grupos_privacy_pause,
      ].join(' '),
      send: l.grupos_join_action,
      working: l.grupos_join_checking,
      replies: {
        GroupJoinReply.joined: l.grupos_page_joined,
        GroupJoinReply.badCode: l.grupos_err_bad_code,
        GroupJoinReply.codeExpired: l.grupos_err_code_expired,
        GroupJoinReply.failed: l.grupos_page_failed,
      },
    );
    GroupJoinPageSession? session;
    try {
      session = await page.publish(texts: texts, onRequest: _fromPhone);
    } catch (_) {
      // Sin página queda el teclado: no es un error que enseñar.
    }
    _publishing = false;
    if (!mounted) {
      unawaited(session?.close());
      return;
    }
    setState(() => _session = session);
    _renew?.cancel();
    // Usada o agotada antes de caducar: otra, si aún hace falta.
    unawaited(session?.closed.then((_) {
      if (!mounted || _session != session) return;
      _renew?.cancel();
      setState(() => _session = null);
      if (!widget.service.hasGroup) _publishWhenIdle();
    }));
    if (session != null) {
      final left = session.expires.difference(DateTime.now());
      _renew = Timer(left.isNegative ? Duration.zero : left, () {
        final old = _session;
        if (!mounted) return;
        setState(() => _session = null);
        unawaited(old?.close());
        if (!widget.service.hasGroup) _publishWhenIdle();
      });
    }
  }

  /// Publica otra página en cuanto no se esté comprobando un código.
  void _publishWhenIdle() {
    // Con el límite del día agotado no se invita a repetir desde el móvil.
    if (_error == GroupError.quota) return;
    if (_stage == _Stage.busy) {
      _republish = true;
    } else {
      unawaited(_publish());
    }
  }

  Future<GroupJoinReply> _fromPhone(GroupJoinRequest request) async {
    if (!mounted || _stage == _Stage.busy) return GroupJoinReply.failed;
    final code = GroupInviteLinks.codeIn(request.code);
    if (code == null) {
      setState(() => _error = GroupError.badCode);
      return GroupJoinReply.badCode;
    }
    final nick = clipGroupText(request.nick, GroupService.maxNick);
    if (nick.isNotEmpty) _nick.text = nick;
    final share = request.share;
    if (share != null) _share = share;
    _setCode(code);
    final error = await _join();
    return switch (error) {
      null => GroupJoinReply.joined,
      GroupError.badCode => GroupJoinReply.badCode,
      GroupError.codeExpired => GroupJoinReply.codeExpired,
      _ => GroupJoinReply.failed,
    };
  }

  // ── El código ─────────────────────────────────────────────────────────────

  void _setCode(String code, {bool advance = true}) {
    final l = context.loc;
    setState(() {
      _code = code;
      _error = null;
      _nothingPasted = false;
      if (_codeField.text.replaceAll('-', '') != code) {
        _codeField.text = GroupCode.format(code);
      }
      if (_complete && advance && _tv) {
        _stage = _Stage.confirm;
      } else if (!_complete && _stage == _Stage.confirm && _tv) {
        _stage = _Stage.code;
      }
    });
    if (_tv) {
      groupAnnounce(
          context, l.grupos_code_progress(code.length, GroupCode.length));
    }
    if (_stage == _Stage.confirm && _tv) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _joinButton.requestFocus();
      });
    }
  }

  void _type(String char) {
    if (_complete) return;
    // Lo mismo que hace el servicio al leerlo: O es 0, I y L son 1.
    final fixed = switch (char.toUpperCase()) {
      'O' => '0',
      'I' || 'L' => '1',
      final c => c,
    };
    if (fixed.length != 1 || !GroupCode.alphabet.contains(fixed)) return;
    _setCode('$_code$fixed');
  }

  void _backspace() {
    if (_code.isEmpty) return;
    _setCode(_code.substring(0, _code.length - 1));
  }

  /// Teclado físico o ratón aéreo con teclas: también escribe.
  KeyEventResult _onHardwareKey(FocusNode _, KeyEvent event) {
    if (_stage != _Stage.code || event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.backspace) {
      _backspace();
      return KeyEventResult.handled;
    }
    final char = event.character;
    if (char != null &&
        char.length == 1 &&
        RegExp('[0-9A-Za-z]').hasMatch(char)) {
      _type(char);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _onFieldChanged(String text) {
    // Pegar en el campo un enlace o el mensaje entero también vale.
    final found = text.length > GroupCode.length + 1
        ? GroupInviteLinks.codeIn(text)
        : null;
    final code = found ??
        text
            .toUpperCase()
            .split('')
            .map((c) => switch (c) { 'O' => '0', 'I' || 'L' => '1', _ => c })
            .where(GroupCode.alphabet.contains)
            .take(GroupCode.length)
            .join();
    final shown = GroupCode.format(code);
    if (shown != text) {
      _codeField.value = TextEditingValue(
        text: shown,
        selection: TextSelection.collapsed(offset: shown.length),
      );
    }
    setState(() {
      _code = code;
      _error = null;
      _nothingPasted = false;
    });
  }

  Future<void> _paste() async {
    String? text;
    try {
      text = await (widget.readClipboard?.call() ??
          Clipboard.getData(Clipboard.kTextPlain).then((d) => d?.text));
    } catch (_) {
      text = null;
    }
    if (!mounted) return;
    final code = text == null ? null : GroupInviteLinks.codeIn(text);
    if (code == null) {
      setState(() => _nothingPasted = true);
      return;
    }
    _setCode(code);
  }

  // ── Unirse ────────────────────────────────────────────────────────────────

  Future<GroupError?> _join() async {
    if (_stage == _Stage.busy) return GroupError.server;
    final l = context.loc;
    final nick = clipGroupText(_nick.text, GroupService.maxNick);
    if (!_complete || nick.isEmpty) return GroupError.badCode;
    setState(() {
      _stage = _Stage.busy;
      _error = null;
    });
    GroupError? error;
    try {
      await widget.service.join(code: _code, nick: nick, share: _share);
    } on GroupException catch (e) {
      error = e.error;
    } on StateError {
      // Ya hay grupo en este aparato (se unió por otro camino entretanto).
      error = widget.service.hasGroup ? null : GroupError.server;
    } catch (_) {
      error = GroupError.invalidResponse;
    }
    if (!mounted) return error;
    if (error == null) {
      GroupJoinScreen._draft = null;
      _code = '';
      RensiToast.show(context, l.grupos_joined, icon: RensiIcons.check);
      groupAnnounce(context, l.grupos_joined);
      Navigator.of(context).pop(true);
      return null;
    }
    if (_republish) {
      _republish = false;
      if (error != GroupError.quota) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_publish());
        });
      }
    }
    final wrongCode =
        error == GroupError.badCode || error == GroupError.codeExpired;
    setState(() {
      _error = error;
      // Con el código mal se vuelve a él, sin borrarlo: suele ser una letra.
      _stage = !_tv || wrongCode ? _Stage.code : _Stage.confirm;
    });
    groupAnnounce(
        context, groupErrorText(context, error, task: GroupTask.join));
    return error;
  }

  void _changeCode() {
    setState(() {
      _stage = _Stage.code;
      _error = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _firstKey.requestFocus();
    });
  }

  // ── Lo que se ve ──────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    return PopScope(
      // En la TV, ATRÁS desde el repaso vuelve al código; no lo pierde.
      canPop: !(_tv && _stage == _Stage.confirm) && _stage != _Stage.busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _stage == _Stage.confirm) _changeCode();
      },
      child: GroupPage(
        title: l.grupos_join_title,
        child: switch (_stage) {
          _ when !_nickReady => GroupBusy(label: l.grupos_loading_form),
          _Stage.busy => GroupBusy(label: l.grupos_join_checking),
          _Stage.confirm when _tv => _confirm(context),
          _ => _tv ? _tvCode(context) : _phone(context),
        },
      ),
    );
  }

  Widget? _errorNotice(BuildContext context) {
    final l = context.loc;
    final e = _error;
    if (e != null) {
      return GroupNotice(
        groupErrorText(context, e, task: GroupTask.join),
        key: const ValueKey('f:grupo-unirse:error'),
        error: true,
      );
    }
    if (_nothingPasted) {
      return GroupNotice(l.grupos_paste_nothing,
          key: const ValueKey('f:grupo-unirse:error'), error: true);
    }
    return null;
  }

  /// Con el límite del día agotado no se ofrece repetir: gastaría más.
  bool get _canRetry => _error != GroupError.quota;

  Widget _nickField() => GroupTextField(
        key: const ValueKey('f:grupo-unirse:apodo'),
        controller: _nick,
        label: context.loc.grupos_nick_label,
        maxLength: GroupService.maxNick,
        onChanged: (_) => setState(() {}),
      );

  Widget _joinActions(BuildContext context) {
    final l = context.loc;
    final ready = _complete && _nick.text.trim().isNotEmpty;
    return Wrap(spacing: RensiSpace.s2, runSpacing: RensiSpace.s2, children: [
      if (_canRetry)
        RensiButton.primary(
          key: const ValueKey('f:grupo-unirse:unirme'),
          label: l.grupos_join_action,
          focusNode: _joinButton,
          autofocus: _tv,
          onPressed: ready ? () => unawaited(_join()) : null,
        ),
      if (_tv)
        RensiButton(
          key: const ValueKey('f:grupo-unirse:cambiar'),
          label: l.grupos_join_change_code,
          onPressed: _changeCode,
        ),
      RensiButton(
        key: const ValueKey('f:grupo-unirse:cancelar'),
        label: l.grupos_cancel,
        autofocus: _tv && !_canRetry,
        onPressed: () => Navigator.of(context).pop(false),
      ),
    ]);
  }

  /// TV, paso 1: el teclado y, si hay página local, el QR.
  Widget _tvCode(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final session = _session;
    final notice = _errorNotice(context);
    final keyboard = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // El aviso ocupa el sitio de la instrucción: el teclado no se mueve.
        if (notice != null)
          notice
        else ...[
          Text(l.grupos_join_type, style: t.bodyLarge),
          const SizedBox(height: RensiSpace.s3),
        ],
        GroupCodeView(_code, size: 40, live: true),
        const SizedBox(height: RensiSpace.s2),
        Text(
          l.grupos_code_progress(_code.length, GroupCode.length),
          key: const ValueKey('f:grupo-unirse:progreso'),
          style: t.body.copyWith(color: c.text2),
        ),
        const SizedBox(height: RensiSpace.s3),
        GroupCodeKeyboard(
          firstKey: _firstKey,
          onKey: _type,
          onBackspace: _backspace,
          onClear: () => _setCode(''),
        ),
      ],
    );
    return Focus(
      // Solo escucha: el foco vive en las teclas.
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onHardwareKey,
      child: Padding(
        padding: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.marginV),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: SingleChildScrollView(child: keyboard)),
            if (session != null) ...[
              const SizedBox(width: RensiSpace.s6),
              SizedBox(
                width: 240,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(l.grupos_join_phone_title, style: t.heading),
                    ),
                    const SizedBox(height: RensiSpace.s2),
                    Text(l.grupos_join_phone_body,
                        style: t.body.copyWith(color: c.text2)),
                    const SizedBox(height: RensiSpace.s3),
                    DriveQr(
                      key: const ValueKey('f:grupo-unirse:qr'),
                      data: '${session.address}',
                      label: l.grupos_join_qr_label,
                      size: 200,
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// TV, paso 2: repasar y unirse. El foco nace en «Unirme».
  Widget _confirm(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    final notice = _errorNotice(context);
    return GroupList(children: [
      Text(l.grupos_join_review, style: t.bodyLarge),
      const SizedBox(height: RensiSpace.s3),
      GroupCodeView(_code, size: 40),
      const SizedBox(height: RensiSpace.s4),
      if (notice != null) notice,
      _joinActions(context),
      const SizedBox(height: RensiSpace.s4),
      _nickField(),
      const SizedBox(height: RensiSpace.s2),
      _shareToggle(),
      const SizedBox(height: RensiSpace.s3),
      const GroupPrivacyText(),
    ]);
  }

  Widget _shareToggle() => GroupShareToggle(
        key: const ValueKey('f:grupo-unirse:compartir'),
        on: _share,
        onChanged: (v) => setState(() => _share = v),
      );

  /// Teléfono y tableta: todo en una página.
  Widget _phone(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final notice = _errorNotice(context);
    return GroupList(children: [
      Text(l.grupos_join_intro, style: t.bodyLarge),
      const SizedBox(height: RensiSpace.s4),
      // El código se escribe de izquierda a derecha en cualquier idioma.
      Directionality(
        textDirection: TextDirection.ltr,
        child: TextField(
          key: const ValueKey('f:grupo-unirse:codigo'),
          controller: _codeField,
          autofocus: _code.isEmpty,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.characters,
          keyboardType: TextInputType.visiblePassword,
          textInputAction: TextInputAction.done,
          style: t.bodyLarge.copyWith(
            fontSize: 28,
            height: 1.3,
            fontWeight: FontWeight.w700,
            letterSpacing: 3,
            color: c.text,
          ),
          decoration: InputDecoration(
            labelText: l.grupos_code_label,
            helperText: l.grupos_code_progress(_code.length, GroupCode.length),
          ),
          onChanged: _onFieldChanged,
        ),
      ),
      const SizedBox(height: RensiSpace.s2),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: RensiButton(
          key: const ValueKey('f:grupo-unirse:pegar'),
          icon: RensiIcons.paste,
          label: l.grupos_paste,
          onPressed: () => unawaited(_paste()),
        ),
      ),
      const SizedBox(height: RensiSpace.s4),
      _nickField(),
      const SizedBox(height: RensiSpace.s2),
      _shareToggle(),
      const SizedBox(height: RensiSpace.s3),
      if (notice != null) notice,
      _joinActions(context),
      const SizedBox(height: RensiSpace.s5),
      const GroupPrivacyText(),
    ]);
  }
}
