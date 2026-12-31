import 'dart:async';
import 'package:rensi_iptv/controllers/m3u_controller.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/m3u/m3u_data_loader_screen.dart';
import 'package:rensi_iptv/services/m3u_parser.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/utils/picker_helper.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';
import 'package:provider/provider.dart';
import '../../../../controllers/playlist_controller.dart';
import '../../models/m3u_item.dart';
import '../../utils/show_loading_dialog.dart';
import 'package:rensi_iptv/screens/playlist_form_support.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';
import 'package:rensi_iptv/widgets/tv/tv_page_focus.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

class NewM3uPlaylistScreen extends StatefulWidget {
  const NewM3uPlaylistScreen({
    super.key,
    this.initialUrl,
    this.initialFileName,
    this.initialFileBytes,
  });

  /// «Abrir con Rensi»: la dirección o el archivo ya elegidos en otra app.
  final String? initialUrl;
  final String? initialFileName;
  final Uint8List? initialFileBytes;

  @override
  NewM3uPlaylistScreenState createState() => NewM3uPlaylistScreenState();
}

class NewM3uPlaylistScreenState extends State<NewM3uPlaylistScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _urlController = TextEditingController();
  // Focus nodes drive D-pad / IME-next navigation between fields and the
  // submit button. Without them a TV remote cannot move from one field to
  // the next without going back to a touch gesture.
  final _nameNode = FocusNode(debugLabel: 'm3u-name');
  final _urlNode = FocusNode(debugLabel: 'm3u-url');
  final _submitNode = FocusNode(debugLabel: 'm3u-submit');
  final _urlSourceNode = FocusNode(debugLabel: 'm3u-source-url');
  final _fileSourceNode = FocusNode(debugLabel: 'm3u-source-file');
  final _filePickNode = FocusNode(debugLabel: 'm3u-file');
  bool _isUrlSource = true;
  bool _isFormValid = false;
  String? _selectedFileName;
  Uint8List? _selectedFileBytes;
  bool _submitting = false;

  /// Kept here and not in the shared PlaylistController, whose error replaces
  /// the whole playlist list when the viewer goes back.
  String? _nameError;
  String? _formError;

  void _onEdited(String _) {
    if (_nameError == null && _formError == null) return;
    setState(() => _nameError = _formError = null);
  }

  @override
  void initState() {
    super.initState();
    _nameController.text = suggestPlaylistName(
        'M3U Playlist-', context.read<PlaylistController>().playlists);
    _urlController.text = widget.initialUrl ?? '';
    _selectedFileBytes = widget.initialFileBytes;
    _selectedFileName = widget.initialFileName;
    _isUrlSource = widget.initialFileBytes == null;
    _isFormValid = _nameController.text.trim().isNotEmpty &&
        (_selectedFileBytes != null || _urlController.text.trim().isNotEmpty);
    _nameController.addListener(_validateForm);
    _urlController.addListener(_validateForm);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    _nameNode.dispose();
    _urlNode.dispose();
    _submitNode.dispose();
    _urlSourceNode.dispose();
    _fileSourceNode.dispose();
    _filePickNode.dispose();
    super.dispose();
  }

  void _validateForm() {
    setState(() {
      _isFormValid =
          _nameController.text.trim().isNotEmpty &&
          (_isUrlSource
              ? _urlController.text.trim().isNotEmpty
              : _selectedFileBytes != null);
    });
  }

  void _onSourceTypeChanged(bool isUrl) {
    setState(() {
      _isUrlSource = isUrl;
      if (isUrl) {
        _selectedFileName = null;
        _selectedFileBytes = null;
      } else {
        _urlController.clear();
      }
    });
    _validateForm();
  }

  Future<void> _pickFile() async {
    try {
      // pickFileBytes dispatches to the in-app FileBrowserScreen on
      // TV / large screens (Mi Box, where the SAF picker is missing)
      // and to file_picker everywhere else. Either channel returns
      // the bytes ready to feed M3uParser.parseM3uBytes.
      final picked = await pickFileBytes(
        context: context,
        title: context.loc.select_m3u_file,
        extensions: const ['m3u', 'm3u8'],
      );
      if (picked != null) {
        setState(() {
          _selectedFileName = picked.name;
          _selectedFileBytes = picked.bytes;
        });
        _validateForm();
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.loc.file_selection_error)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text(context.loc.m3u_playlist)),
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
                  _buildHeader(colorScheme),
                  SizedBox(height: 32),
                  _buildPlaylistNameField(colorScheme),
                  SizedBox(height: 20),
                  _buildSourceTypeSelector(colorScheme),
                  SizedBox(height: 20),
                  _isUrlSource
                      ? _buildUrlField(colorScheme)
                      : _buildFilePickerField(colorScheme),
                  SizedBox(height: 32),
                  _buildSaveButton(controller, colorScheme),
                  if (_formError != null) ...[
                    SizedBox(height: 20),
                    PlaylistFormErrorCard(
                      title: context.loc.error_occurred_title,
                      message: _formError!,
                    ),
                  ],
                  SizedBox(height: 20),
                  TvReadable(child: _buildInfoCard(colorScheme)),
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

  Widget _buildHeader(ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 60,
          height: 60,
          decoration: BoxDecoration(
            color: colorScheme.tertiary,
            borderRadius: BorderRadius.circular(30),
          ),
          child: Icon(
            Icons.playlist_play,
            size: 30,
            color: colorScheme.onTertiary,
          ),
        ),
        SizedBox(height: 16),
        Text(
          context.loc.m3u_playlist,
          style: TextStyle(
            fontFamily: 'Bricolage Grotesque',
            letterSpacing: -0.7,
            fontSize: AppThemes.h1Size,
            fontWeight: FontWeight.bold,
            color: colorScheme.onSurface,
          ),
        ),
        SizedBox(height: 8),
        Text(
          context.loc.m3u_playlist_load_description,
          style: TextStyle(
            fontSize: AppThemes.bodySmallSize,
            color: colorScheme.onSurface.withOpacity(0.7),
          ),
        ),
        if (ResponsiveHelper.isTenFoot(context))
          Text(
            context.loc.foc_form_remote_hint,
            style: TextStyle(
              fontSize: AppThemes.bodySmallSize,
              color: colorScheme.onSurface.withValues(alpha: 0.7),
            ),
          ),
      ],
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
          // The active source, not whichever half is nearer to the caret.
          downNode: _isUrlSource ? _urlSourceNode : _fileSourceNode,
          builder: (context, field) => TextFormField(
          controller: _nameController,
          focusNode: field.focusNode,
          readOnly: field.readOnly,
          onTap: field.onTap,
          onEditingComplete: field.onEditingComplete,
          onChanged: _onEdited,
          // Focus the first field on every platform. On TV this only places
          // the ring: the keyboard waits for OK (see TvFieldTraversal).
          autofocus: true,
          textInputAction: TextInputAction.next,
          onFieldSubmitted: (_) {
            if (_isUrlSource) {
              _urlNode.requestFocus();
            } else {
              _filePickNode.requestFocus();
            }
          },
          decoration: InputDecoration(
            errorText: _nameError,
            errorMaxLines: 2,
            hintText: context.loc.playlist_name_hint,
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
              return context.loc.playlist_name_min_length;
            }
            return null;
          },
        )),
      ],
    );
  }

  Widget _buildSourceTypeSelector(ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.loc.source_type,
          style: TextStyle(
            fontSize: AppThemes.bodySmallSize,
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurface,
          ),
        ),
        SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            border: Border.all(color: colorScheme.outline),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Expanded(
                child: FocusHighlight(
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    bottomLeft: Radius.circular(12),
                  ),
                  child: InkWell(
                  focusNode: _urlSourceNode,
                  onTap: () => _onSourceTypeChanged(true),
                  child: Container(
                    padding: EdgeInsets.symmetric(vertical: 16, horizontal: 20),
                    decoration: BoxDecoration(
                      // F4: el segmento seleccionado lleva TEXTO (onAccent) → su
                      // relleno usa accentInk (≥4.5), no el accent crudo (~3.8).
                      color: _isUrlSource
                          ? rensi(context).accentInk
                          : Colors.transparent,
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(12),
                        bottomLeft: Radius.circular(12),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.link,
                          color: _isUrlSource
                              ? colorScheme.onPrimary
                              : colorScheme.onSurface,
                        ),
                        SizedBox(width: 8),
                        // Flexible + ellipsis: the localised label overflowed
                        // this segment by 17px on a 360dp phone.
                        Flexible(
                          child: Text(
                            context.loc.url,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: _isUrlSource
                                  ? colorScheme.onPrimary
                                  : colorScheme.onSurface,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  ),
                ),
              ),
              Container(width: 1, height: 56, color: colorScheme.outline),
              Expanded(
                child: FocusHighlight(
                  borderRadius: const BorderRadius.only(
                    topRight: Radius.circular(12),
                    bottomRight: Radius.circular(12),
                  ),
                  child: InkWell(
                  focusNode: _fileSourceNode,
                  onTap: () => _onSourceTypeChanged(false),
                  child: Container(
                    padding: EdgeInsets.symmetric(vertical: 16, horizontal: 20),
                    decoration: BoxDecoration(
                      // F4: relleno accentInk para texto ≥4.5 (no accent crudo).
                      color: !_isUrlSource
                          ? rensi(context).accentInk
                          : Colors.transparent,
                      borderRadius: BorderRadius.only(
                        topRight: Radius.circular(12),
                        bottomRight: Radius.circular(12),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.folder,
                          color: !_isUrlSource
                              ? colorScheme.onPrimary
                              : colorScheme.onSurface,
                        ),
                        SizedBox(width: 8),
                        // Flexible + ellipsis: the localised label overflowed
                        // this segment by 17px on a 360dp phone.
                        Flexible(
                          child: Text(
                            context.loc.file,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: !_isUrlSource
                                  ? colorScheme.onPrimary
                                  : colorScheme.onSurface,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildUrlField(ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.loc.m3u_url,
          style: TextStyle(
            fontSize: AppThemes.bodySmallSize,
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurface,
          ),
        ),
        SizedBox(height: 8),
        TvFieldTraversal.editOnOk(
          focusNode: _urlNode,
          upNode: _urlSourceNode,
          builder: (context, field) => TextFormField(
          controller: _urlController,
          focusNode: field.focusNode,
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
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) {
            // With a remote, "done" closes the keyboard and stays here.
            if (ResponsiveHelper.isTenFoot(context)) return;
            _urlNode.unfocus();
            _submitNode.requestFocus();
          },
          decoration: InputDecoration(
            hintText: context.loc.m3u_url_hint,
            prefixIcon: Icon(Icons.link, color: colorScheme.primary),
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
              return context.loc.m3u_url_required;
            }

            // Normalize FIRST (prepend http:// to a bare host like
            // `dominio.com:8080`) so a non-technical user pasting a host without
            // scheme is accepted instead of hard-rejected. _savePlaylist applies
            // the same normalization, so what validates is what gets used.
            final uri = Uri.tryParse(withHttpScheme(value));
            if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
              return context.loc.url_format_error;
            }

            if (!['http', 'https'].contains(uri.scheme)) {
              return context.loc.url_scheme_error;
            }

            return null;
          },
        )),
      ],
    );
  }

  Widget _buildFilePickerField(ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.loc.m3u_file,
          style: TextStyle(
            fontSize: AppThemes.bodySmallSize,
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurface,
          ),
        ),
        SizedBox(height: 8),
        FocusHighlight(
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
          focusNode: _filePickNode,
          onTap: _pickFile,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: double.infinity,
            padding: EdgeInsets.symmetric(vertical: 16, horizontal: 16),
            decoration: BoxDecoration(
              border: Border.all(color: colorScheme.outline),
              borderRadius: BorderRadius.circular(12),
              color: colorScheme.surface,
            ),
            child: Row(
              children: [
                Icon(
                  _selectedFileBytes != null ? Icons.check_circle : Icons.folder,
                  color: _selectedFileBytes != null
                      ? colorScheme.primary
                      : colorScheme.primary.withOpacity(0.6),
                ),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _selectedFileBytes != null
                        ? _selectedFileName ?? context.loc.file_selected
                        : context.loc.select_m3u_file,
                    style: TextStyle(
                      color: _selectedFileBytes != null
                          ? colorScheme.onSurface
                          : colorScheme.onSurface.withOpacity(0.6),
                    ),
                  ),
                ),
                Icon(
                  Icons.arrow_forward_ios,
                  size: 16,
                  color: colorScheme.onSurface.withOpacity(0.6),
                ),
              ],
            ),
          ),
        ),
        ),
        if (_selectedFileBytes == null && !_isUrlSource)
          Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              context.loc.please_select_m3u_file,
              style: TextStyle(color: colorScheme.error, fontSize: AppThemes.tenFoot(context, 12)),
            ),
          ),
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
      // F4: FilledButton toma accentInk+onAccent del tema (label ≥4.5 en los 6
      // presets); antes primary crudo daba ~3.8:1 (fallaba AA).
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
                    Text(
                      context.loc.processing,
                      style: TextStyle(fontSize: AppThemes.bodySmallSize, fontWeight: FontWeight.w600),
                    ),
                  ],
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.save, size: 20),
                    SizedBox(width: 8),
                    // Flexible: the label is localised, and on a 360dp phone the
                    // Spanish string overflowed the button by 199px — a hard
                    // layout error, invisible in a profile build.
                    Flexible(
                      child: Text(
                        context.loc.create_playlist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            TextStyle(fontSize: AppThemes.bodySmallSize, fontWeight: FontWeight.w600),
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
            context.loc.m3u_info_message,
            style: TextStyle(
              color: colorScheme.onPrimaryContainer,
              fontSize: AppThemes.tenFoot(context, 13),
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  /// Map an [M3uParseException] code to the localized message so the error card
  /// says WHY it failed (bad URL / HTTP 404 / too large / offline) instead of a
  /// generic "M3U Error". Takes [loc] (captured before the await) rather than
  /// reading `context` — the catch runs after an await where the widget may be
  /// disposed.
  String _localizeM3uError(AppLocalizations loc, M3uParseException ex) {
    final detail = ex.detail ?? '';
    switch (ex.code) {
      case 'm3u_url_invalid_scheme':
        return loc.m3u_url_invalid_scheme;
      case 'm3u_url_http_status':
        return loc.m3u_url_http_status(detail);
      case 'm3u_url_response_too_large':
        return loc.m3u_url_response_too_large;
      case 'm3u_url_fetch_failed':
        return loc.m3u_url_fetch_failed(detail);
      case 'm3u_file_read_failed':
        return loc.m3u_file_read_failed(detail);
      default:
        return loc.m3u_error;
    }
  }

  Future<void> _savePlaylist() async {
    if (_submitting) return;
    setState(() => _nameError = _formError = null);
    if (!validateAndFocusError(context, _formKey)) return;
    if (!_isUrlSource && _selectedFileBytes == null) {
      // The message is already under the picker; take the remote to it.
      if (ResponsiveHelper.isTenFoot(context)) focusAfresh(_filePickNode);
      return;
    }
    setState(() => _submitting = true);
    try {
      await _createAndLoad();
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _createAndLoad() async {

    final playlistController = Provider.of<PlaylistController>(
      context,
      listen: false,
    );
    // Capture everything that depends on `context` BEFORE any await, so the
    // teardown below never touches a possibly-disposed State.context:
    //  - loc: for building messages after the parse.
    //  - dialogNav: showDialog uses the ROOT navigator, which outlives this
    //    widget — popping it in `finally` dismisses the loading dialog even if
    //    the user navigated away mid-fetch (previously it leaked).
    final loc = context.loc;
    final dialogNav = Navigator.of(context, rootNavigator: true);

    playlistController.clearError();

    final sourceUrl =
        _isUrlSource ? withHttpScheme(_urlController.text) : _selectedFileName;

    final playlist = await playlistController.createPlaylist(
      name: _nameController.text.trim(),
      type: PlaylistType.m3u,
      url: sourceUrl,
    );

    final errorKey = playlistController.errorKey;
    if (playlist == null) playlistController.clearError();
    if (!mounted) return;
    if (playlist == null) {
      // Say what went wrong, where it can be fixed.
      final message = playlistErrorMessage(loc, errorKey);
      final duplicate = errorKey == 'playlist_name_already_exists';
      setState(() {
        if (duplicate) {
          _nameError = message;
        } else {
          _formError = message;
        }
      });
      if (duplicate && ResponsiveHelper.isTenFoot(context)) {
        focusAfresh(_nameNode);
      }
      return;
    }

    List<M3uItem> m3uItems = [];
    String? errorMsg;
    // Latch: if the user dismisses the loading dialog with the hardware BACK
    // during the parse (barrierDismissible:false doesn't block hardware back),
    // its Future completes and flips this to false, so the finally below does
    // NOT pop again — a second pop would remove the underlying screen.
    var dialogOpen = true;
    showLoadingDialog(context, loc.loading_m3u).then((_) => dialogOpen = false);

    try {
      if (_isUrlSource) {
        // Never log the playlist URL: M3U/Xtream get.php URLs embed
        // username/password in the query string. sourceUrl is non-null in the
        // URL branch (it came from withHttpScheme); type the map as
        // <String,String> so compute() infers the right callback signature.
        final params = <String, String>{'id': playlist.id, 'url': sourceUrl!};
        // .timeout bounds a panel that accepts the connection but never sends a
        // body (the "spinner that never resolves" symptom) — the HttpClient's
        // connectionTimeout only covers TCP setup, not the response.
        m3uItems = await compute(M3uParser.parseM3uUrl, params)
            .timeout(const Duration(seconds: 45));
      } else {
        // Read straight from the bytes the picker handed us — no second
        // file-system hop, no permission prompt.
        final params = <String, Object>{
          'id': playlist.id,
          'bytes': _selectedFileBytes!,
        };
        m3uItems = await compute(M3uParser.parseM3uBytes, params)
            .timeout(const Duration(seconds: 45));
      }
    } on TimeoutException {
      errorMsg = loc.m3u_url_fetch_failed('timeout');
    } on M3uParseException catch (ex) {
      errorMsg = _localizeM3uError(loc, ex);
    } catch (_) {
      errorMsg = loc.m3u_error;
    } finally {
      // Dismiss the loading dialog unless the user already did (via hardware
      // BACK) — the latch prevents a double-pop that would drop the screen.
      if (dialogOpen) dialogNav.pop();
    }

    if (errorMsg != null || m3uItems.isEmpty) {
      await playlistController.deletePlaylist(playlist.id);
      if (mounted) setState(() => _formError = errorMsg ?? loc.m3u_error);
      return;
    }

    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (context) =>
            M3uDataLoaderScreen(playlist: playlist, m3uItems: m3uItems),
      ),
    );
  }
}
