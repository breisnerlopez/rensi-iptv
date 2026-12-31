import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_data_loader_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../../../controllers/playlist_controller.dart';
import '../../../../models/api_configuration_model.dart';
import '../../../../models/playlist_model.dart';
import 'package:rensi_iptv/controllers/active_playlist_controller.dart';
import 'package:rensi_iptv/screens/playlist_access_gate.dart';
import 'package:rensi_iptv/screens/playlist_form_support.dart';
import 'package:rensi_iptv/services/playlist_problem.dart';
import 'package:rensi_iptv/services/xtream_sign_in_check.dart';
import 'package:rensi_iptv/widgets/tv/tv_page_focus.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

class NewXtreamCodePlaylistScreen extends StatefulWidget {
  const NewXtreamCodePlaylistScreen({
    super.key,
    this.editing,
    this.atRoot = false,
  });

  /// Lista que se cambia, con su mismo id; null = una nueva.
  final Playlist? editing;

  /// Ocupa el arranque porque a [editing] le faltan datos.
  final bool atRoot;

  @override
  NewXtreamCodePlaylistScreenState createState() =>
      NewXtreamCodePlaylistScreenState();
}

class NewXtreamCodePlaylistScreenState
    extends State<NewXtreamCodePlaylistScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _urlController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  // FocusNodes drive D-pad / IME-next traversal between the four fields
  // and the submit button. Without explicit nodes a TV remote cannot
  // chain through the form without going back to a pointer gesture.
  final _nameNode = FocusNode(debugLabel: 'xc-name');
  final _urlNode = FocusNode(debugLabel: 'xc-url');
  final _usernameNode = FocusNode(debugLabel: 'xc-username');
  final _passwordNode = FocusNode(debugLabel: 'xc-password');
  final _submitNode = FocusNode(debugLabel: 'xc-submit');
  // Buttons inside the fields: off the up/down path on TV, reached with RIGHT.
  final _urlPasteNode = FocusNode(debugLabel: 'xc-url-paste');
  final _usernamePasteNode = FocusNode(debugLabel: 'xc-username-paste');
  final _passwordPasteNode = FocusNode(debugLabel: 'xc-password-paste');
  final _passwordRevealNode = FocusNode(debugLabel: 'xc-password-reveal');

  bool _obscurePassword = true;
  bool _isFormValid = false;
  bool _named = false;

  /// The account is being checked or saved.
  bool _submitting = false;

  /// What the server or the store objected to, shown on the field to blame.
  /// Kept here and not in the shared PlaylistController, whose error replaces
  /// the whole playlist list when the viewer goes back.
  String? _nameError;
  String? _urlError;
  String? _credentialsError;
  String? _formError;

  void _clearServerErrors() {
    _nameError = _urlError = _credentialsError = _formError = null;
  }

  @override
  void initState() {
    super.initState();
    revealBelowOnFocus(_submitNode);
    if (widget.editing case final p?) {
      _urlController.text = p.url ?? '';
      _usernameController.text = p.username ?? '';
      _passwordController.text = p.password ?? '';
    }
    _nameController.addListener(_validateForm);
    _urlController.addListener(_validateForm);
    _usernameController.addListener(_validateForm);
    _passwordController.addListener(_validateForm);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_named) return;
    _named = true;
    _nameController.text = widget.editing?.name ??
        suggestPlaylistName('${context.loc.dat_list_name} ',
            context.read<PlaylistController>().playlists);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _nameNode.dispose();
    _urlNode.dispose();
    _usernameNode.dispose();
    _passwordNode.dispose();
    _submitNode.dispose();
    _urlPasteNode.dispose();
    _usernamePasteNode.dispose();
    _passwordPasteNode.dispose();
    _passwordRevealNode.dispose();
    super.dispose();
  }

  // Lets a remote-control user drop a long URL/user/pass into a field
  // without typing it character-by-character on a D-pad keyboard.
  Future<void> _pasteInto(TextEditingController controller) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text != null && text.trim().isNotEmpty) {
      controller.text = text.trim();
      controller.selection = TextSelection.collapsed(
        offset: controller.text.length,
      );
    }
  }

  bool get _tv => ResponsiveHelper.isTenFoot(context);

  String get _title => widget.editing == null
      ? context.loc.foc_xtream_title
      : context.loc.aju_list_edit;

  /// En una TV no hay de dónde pegar.
  Widget? _pasteButton(FocusNode node, TextEditingController controller) => _tv
      ? null
      : PlaylistFieldButton(
          focusNode: node,
          icon: RensiIcons.paste,
          tooltip: context.loc.paste,
          onPressed: () => _pasteInto(controller),
        );

  void _validateForm() {
    setState(() {
      _isFormValid =
          _nameController.text.trim().isNotEmpty &&
          _urlController.text.trim().isNotEmpty &&
          _usernameController.text.trim().isNotEmpty &&
          _passwordController.text.trim().isNotEmpty;
    });
  }

  /// Any edit answers the complaint; leaving it up would keep blaming a value
  /// that is no longer there.
  void _onEdited(String _) {
    if (_nameError == null &&
        _urlError == null &&
        _credentialsError == null &&
        _formError == null) {
      return;
    }
    setState(_clearServerErrors);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    // Con el mando, los cuatro campos y Guardar se ven casi a la vez.
    final gap = ResponsiveHelper.isTenFoot(context) ? 12.0 : 20.0;

    return Scaffold(
      appBar: playlistFormAppBar(context, _title),
      body: Consumer<PlaylistController>(
        builder: (context, controller, child) {
          return SingleChildScrollView(
            // Room to scroll the active field clear of the on-screen keyboard.
            // Without it the IME simply covers the middle of the form: the TV
            // keyboard is a large overlay and the fields ran the full width, so
            // the user could not read what they were typing.
            //
            // On a TV, always leave half a panel after the form: some TV
            // keyboards never report their height, so nothing shrinks and the
            // last fields could not scroll above them.
            padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(context).bottom +
                    (ResponsiveHelper.isTenFoot(context)
                        ? MediaQuery.sizeOf(context).height * 0.5
                        : 0)),
            // RensiSafeColumn instead of a flat 24dp: on TV that margin sat
            // inside the 5% overscan crop, so the form's own focus rings were
            // partly off the picture.
            child: RensiSafeColumn(
              child: ConstrainedBox(
                // A 910dp-wide field is unreadable next to a centred keyboard.
                // Capping the measure keeps the text beside the caret visible.
                constraints: BoxConstraints(
                  maxWidth: ResponsiveHelper.isDesktopOrTV(context)
                      ? 620
                      : double.infinity,
                ),
                child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PlaylistFormHeader(
                    title: _title,
                    description: context.loc.xtream_code_description,
                  ),
                  if (widget.editing?.lacksAccess ?? false)
                    const PlaylistAccessNote(),
                  SizedBox(height: gap + 4),
                  _buildPlaylistNameField(colorScheme),
                  SizedBox(height: gap),
                  _buildUrlField(colorScheme),
                  SizedBox(height: gap),
                  _buildUsernameField(colorScheme),
                  SizedBox(height: gap),
                  _buildPasswordField(colorScheme),
                  SizedBox(height: gap + 4),
                  _buildSaveButton(controller, colorScheme),
                  if (_formError != null) ...[
                    SizedBox(height: gap),
                    PlaylistFormErrorCard(
                      title: context.loc.error_occurred,
                      message: _formError!,
                    ),
                  ],
                  if (widget.atRoot) ...[
                    SizedBox(height: gap),
                    const PlaylistOtherListsButton(),
                  ],
                  SizedBox(height: gap),
                  _buildInfoCard(colorScheme),
                ],
              ),
            ),
            ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPlaylistNameField(ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.loc.playlist_name,
          style: TextStyle(
            fontSize: AppThemes.bodySmallSize,
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurface,
          ),
        ),
        SizedBox(height: 8),
        TvFieldTraversal.editOnOk(
          focusNode: _nameNode,
          builder: (context, field) => TextFormField(
          controller: _nameController,
          focusNode: field.focusNode,
          readOnly: field.readOnly,
          onTap: field.onTap,
          onEditingComplete: field.onEditingComplete,
          onChanged: _onEdited,
          // Focus the first field on every platform. On TV this only places
          // the ring: the keyboard waits for OK (see TvFieldTraversal).
          autofocus: !(widget.editing?.lacksAccess ?? false),
          textInputAction: TextInputAction.next,
          onFieldSubmitted: (_) => _urlNode.requestFocus(),
          decoration: InputDecoration(
            errorText: _nameError,
            errorMaxLines: 2,
            hintText: context.loc.playlist_name_placeholder,
            prefixIcon: Icon(Icons.playlist_add, color: colorScheme.primary),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: colorScheme.outline),
            ),
            // No local focusedBorder: the theme owns the focus ring, and this
            // override painted it orange while every other screen used the
            // white one — the single convention a remote user has to learn.
            
            filled: true,
            fillColor: colorScheme.surface,
          ),
          validator: (value) {
            if (value == null || value.trim().isEmpty) {
              return context.loc.playlist_name_required;
            }
            if (value.trim().length < 2) {
              return context.loc.playlist_name_min_2;
            }
            return null;
          },
        )),
      ],
    );
  }

  Widget _buildUrlField(ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.loc.dat_server_address,
          style: TextStyle(
            fontSize: AppThemes.bodySmallSize,
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurface,
          ),
        ),
        SizedBox(height: 8),
        TvFieldTraversal.editOnOk(
          focusNode: _urlNode,
          trailingNodes: [if (!_tv) _urlPasteNode],
          builder: (context, field) => TextFormField(
          controller: _urlController,
          focusNode: field.focusNode,
          autofocus: widget.editing?.lacksAccess ?? false,
          readOnly: field.readOnly,
          onTap: field.onTap,
          onEditingComplete: field.onEditingComplete,
          onChanged: _onEdited,
          keyboardType: TextInputType.url,
          // An M3U URL carries username= and password=. Without these the IME
          // learns the credential into its dictionary and then offers it as a
          // suggestion pill above the keyboard — on a screen the whole room
          // can see.
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.next,
          onFieldSubmitted: (_) => _usernameNode.requestFocus(),
          decoration: InputDecoration(
            errorText: _urlError,
            errorMaxLines: 2,
            hintText: 'http://example.com:8080',
            prefixIcon: Icon(Icons.link, color: colorScheme.primary),
            suffixIcon: _pasteButton(_urlPasteNode, _urlController),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: colorScheme.outline),
            ),
            // No local focusedBorder: the theme owns the focus ring, and this
            // override painted it orange while every other screen used the
            // white one — the single convention a remote user has to learn.
            
            filled: true,
            fillColor: colorScheme.surface,
          ),
          validator: (value) {
            if (value == null || value.trim().isEmpty) {
              return context.loc.dat_server_address_required;
            }

            final uri = Uri.tryParse(withHttpScheme(value));
            if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
              return context.loc.url_format_validate_error;
            }

            if (!['http', 'https'].contains(uri.scheme)) {
              return context.loc.url_format_validate_error;
            }

            return null;
          },
        )),
      ],
    );
  }

  Widget _buildUsernameField(ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.loc.username,
          style: TextStyle(
            fontSize: AppThemes.bodySmallSize,
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurface,
          ),
        ),
        SizedBox(height: 8),
        TvFieldTraversal.editOnOk(
          focusNode: _usernameNode,
          trailingNodes: [if (!_tv) _usernamePasteNode],
          builder: (context, field) => TextFormField(
          controller: _usernameController,
          focusNode: field.focusNode,
          readOnly: field.readOnly,
          onTap: field.onTap,
          onEditingComplete: field.onEditingComplete,
          onChanged: _onEdited,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.next,
          onFieldSubmitted: (_) => _passwordNode.requestFocus(),
          decoration: InputDecoration(
            errorText: _credentialsError,
            errorMaxLines: 2,
            hintText: context.loc.username_placeholder,
            prefixIcon: Icon(Icons.person, color: colorScheme.primary),
            suffixIcon: _pasteButton(_usernamePasteNode, _usernameController),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: colorScheme.outline),
            ),
            // No local focusedBorder: the theme owns the focus ring, and this
            // override painted it orange while every other screen used the
            // white one — the single convention a remote user has to learn.
            
            filled: true,
            fillColor: colorScheme.surface,
          ),
          validator: (value) {
            if (value == null || value.trim().isEmpty) {
              return context.loc.username_required;
            }
            if (value.trim().length < 3) {
              return context.loc.username_min_3;
            }
            return null;
          },
        )),
      ],
    );
  }

  Widget _buildPasswordField(ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.loc.password,
          style: TextStyle(
            fontSize: AppThemes.bodySmallSize,
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurface,
          ),
        ),
        SizedBox(height: 8),
        TvFieldTraversal.editOnOk(
          focusNode: _passwordNode,
          trailingNodes: [
            if (!_tv) _passwordPasteNode,
            _passwordRevealNode,
          ],
          builder: (context, field) => TextFormField(
          controller: _passwordController,
          focusNode: field.focusNode,
          readOnly: field.readOnly,
          onTap: field.onTap,
          onEditingComplete: field.onEditingComplete,
          onChanged: _onEdited,
          autocorrect: false,
          enableSuggestions: false,
          obscureText: _obscurePassword,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) {
            // With a remote, "done" closes the keyboard and stays here.
            if (ResponsiveHelper.isTenFoot(context)) return;
            _passwordNode.unfocus();
            _submitNode.requestFocus();
          },
          decoration: InputDecoration(
            hintText: context.loc.password_placeholder,
            prefixIcon: Icon(Icons.lock, color: colorScheme.primary),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ?_pasteButton(_passwordPasteNode, _passwordController),
                PlaylistFieldButton(
                  focusNode: _passwordRevealNode,
                  icon: _obscurePassword ? RensiIcons.show : RensiIcons.hide,
                  // Localized label so a screen reader announces the sensitive
                  // reveal-password control (was unlabelled: read as "button").
                  tooltip: _obscurePassword
                      ? context.loc.show_password
                      : context.loc.hide_password,
                  onPressed: () {
                    setState(() {
                      _obscurePassword = !_obscurePassword;
                    });
                  },
                ),
              ],
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: colorScheme.outline),
            ),
            // No local focusedBorder: the theme owns the focus ring, and this
            // override painted it orange while every other screen used the
            // white one — the single convention a remote user has to learn.
            
            filled: true,
            fillColor: colorScheme.surface,
          ),
          validator: (value) {
            if (value == null || value.trim().isEmpty) {
              return context.loc.password_required;
            }
            if (value.length < 3) {
              return context.loc.password_min_3;
            }
            return null;
          },
        )),
      ],
    );
  }

  Widget _buildSaveButton(
    PlaylistController controller,
    ColorScheme colorScheme,
  ) {
    final tv = ResponsiveHelper.isTenFoot(context);
    final busy = _submitting || controller.isLoading;
    return SizedBox(
      height: tv ? 62 : 56, // + the ring's 3dp on each side
      // F4: FilledButton toma accentInk (relleno) + onAccent (texto) del tema →
      // el label pasa AA (≥4.5) en los 6 presets. Antes ElevatedButton con
      // backgroundColor: primary (accent crudo) daba ~3.8:1 (fallaba AA).
      child: FocusHighlight(
        borderRadius: BorderRadius.circular(12),
        child: FilledButton(
          focusNode: _submitNode,
          // A disabled button cannot hold focus, so with a remote it stays
          // enabled: DOWN from the last field must always land here (pressing it
          // early shows what is missing), and it must keep the focus while the
          // request is in flight.
          onPressed: busy
              ? (tv ? () {} : null)
              : (_isFormValid || tv ? _savePlaylist : null),
          style: FilledButton.styleFrom(
            disabledBackgroundColor: colorScheme.onSurface.withOpacity(0.12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            elevation: busy ? 0 : 2,
          ),
          child: busy
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          colorScheme.onPrimary,
                        ),
                      ),
                    ),
                    SizedBox(width: 12),
                    Flexible(
                      child: Text(
                        context.loc.foc_checking_server,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: AppThemes.bodySmallSize, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.save, size: 20),
                    SizedBox(width: 8),
                    // Flexible+ellipsis: long localisations (e.g. de) overflowed the
                    // button on narrow phones — mirror of the M3U save-button fix.
                    Flexible(
                      child: Text(
                        widget.editing == null
                            ? context.loc.submit_create_playlist
                            : context.loc.save,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: AppThemes.bodySmallSize, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildInfoCard(ColorScheme colorScheme) {
    return Container(
      padding: EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.primary),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline, color: colorScheme.primary, size: 20),
              SizedBox(width: 8),
              Text(
                context.loc.info,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
            ],
          ),
          SizedBox(height: 8),
          Text(
            '${context.loc.all_datas_are_stored_in_device}\n${context.loc.url_format_validate_message}',
            style: TextStyle(
              color: colorScheme.onPrimaryContainer,
              fontSize: AppThemes.labelSize,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _savePlaylist() async {
    // One request at a time: the check can take 20 s, and every extra OK used to
    // start another one (and could save the playlist twice).
    if (_submitting) return;
    setState(_clearServerErrors);
    if (!validateAndFocusError(context, _formKey)) return;
    setState(() => _submitting = true);
    try {
      await _checkAndSave();
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _checkAndSave() async {
    final controller = context.read<PlaylistController>();
    final loc = context.loc;
    final url =
        withHttpScheme(_urlController.text).replaceFirst(RegExp(r'/+$'), '');
    final username = _usernameController.text.trim();
    final password = _passwordController.text.trim();

    final editing = widget.editing;
    final updated = editing?.copyWith(
      name: _nameController.text.trim(),
      url: url,
      username: username,
      password: password,
    );
    // Solo el nombre: no hay nada que comprobar ni que descargar.
    if (updated != null &&
        url == editing!.url?.replaceFirst(RegExp(r'/+$'), '') &&
        username == editing.username &&
        password == editing.password) {
      if (await _update(controller, updated) && mounted) Navigator.pop(context);
      return;
    }

    final check = await XtreamSignInCheck.run(
        ApiConfig(baseUrl: url, username: username, password: password));
    if (!mounted) return;
    if (check.status != XtreamSignInStatus.ok) {
      // Don't blame the address when the device is simply offline.
      final unreachable = check.status == XtreamSignInStatus.unreachable ||
          check.status == XtreamSignInStatus.timeout;
      if (unreachable && await isDeviceOffline()) {
        if (mounted) setState(() => _formError = loc.no_connection);
        return;
      }
      if (mounted) _showSignInError(check);
      return;
    }

    if (updated != null) {
      if (!await _update(controller, updated) || !mounted) return;
      final navigator = Navigator.of(context);
      await context.read<ActivePlaylistController>().selectPlaylist(updated);
      // Todo lo de debajo se montó con la cuenta anterior.
      if (navigator.mounted) {
        await navigator.pushAndRemoveUntil<void>(
          MaterialPageRoute(
            builder: (_) =>
                XtreamCodeDataLoaderScreen(playlist: updated, refreshAll: true),
          ),
          (_) => false,
        );
      }
      return;
    }

    controller.clearError();
    final playlist = await controller.createPlaylist(
      name: _nameController.text.trim(),
      type: PlaylistType.xtream,
      url: url,
      username: username,
      password: password,
    );
    final errorKey = controller.errorKey;
    if (playlist == null) controller.clearError();

    if (!mounted) return; // createPlaylist awaited; guard before navigating
    if (playlist != null) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (context) => XtreamCodeDataLoaderScreen(playlist: playlist),
        ),
      );
      return;
    }
    _showSaveError(errorKey);
  }

  /// Say what went wrong, where it can be fixed.
  void _showSaveError(String? errorKey) {
    final message = playlistErrorMessage(context.loc, errorKey);
    if (errorKey == 'playlist_name_already_exists') {
      setState(() => _nameError = message);
      _goTo(_nameNode);
    } else {
      setState(() => _formError = message);
    }
  }

  Future<bool> _update(PlaylistController controller, Playlist updated) async {
    controller.clearError();
    final ok = await controller.updatePlaylist(updated);
    final errorKey = controller.errorKey;
    if (!ok) controller.clearError();
    if (!mounted) return ok;
    if (ok) {
      await onPlaylistEdited(context, updated);
    } else {
      _showSaveError(errorKey);
    }
    return ok;
  }

  void _showSignInError(XtreamSignInResult result) {
    final loc = context.loc;
    switch (result.status) {
      case XtreamSignInStatus.ok:
        return;
      case XtreamSignInStatus.badCredentials:
        setState(() => _credentialsError = loc.foc_signin_bad_credentials);
        _goTo(_usernameNode);
      case XtreamSignInStatus.expired:
        setState(() => _credentialsError = loc.foc_signin_expired);
        _goTo(_usernameNode);
      case XtreamSignInStatus.disabled:
        setState(() => _credentialsError = loc.foc_signin_disabled);
        _goTo(_usernameNode);
      case XtreamSignInStatus.unreachable:
        setState(() => _urlError = loc.foc_signin_unreachable);
        _goTo(_urlNode);
      case XtreamSignInStatus.timeout:
        setState(() => _urlError = loc.foc_signin_timeout);
        _goTo(_urlNode);
      case XtreamSignInStatus.notAPanel:
        setState(() => _urlError = loc.foc_signin_not_panel);
        _goTo(_urlNode);
      case XtreamSignInStatus.httpError:
        setState(() =>
            _formError = loc.foc_signin_http_error(result.httpCode ?? 0));
    }
  }

  /// Takes the viewer to the field that has to change. With touch it only
  /// scrolls there: focusing it would throw the keyboard over the message.
  void _goTo(FocusNode node) {
    if (ResponsiveHelper.isTenFoot(context)) {
      focusAfresh(node);
      return;
    }
    final target = node.context;
    if (target != null) {
      Scrollable.ensureVisible(target,
          alignment: 0.3, duration: const Duration(milliseconds: 200));
    }
  }
}
