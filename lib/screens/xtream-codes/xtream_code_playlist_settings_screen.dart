import 'package:flutter/material.dart';
import 'package:rensi_iptv/models/api_response.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import '../../widgets/playlist_info_widget.dart';
import '../../widgets/server_info_widget.dart';
import '../../widgets/status_card_widget.dart';
import '../../widgets/subscription_info_widget.dart';
import 'package:rensi_iptv/redesign/rensi_settings.dart';
import 'package:rensi_iptv/widgets/tv/tv_page_focus.dart';
import '../settings/general_settings_section.dart';

class XtreamCodePlaylistSettingsScreen extends StatefulWidget {
  final Playlist playlist;

  const XtreamCodePlaylistSettingsScreen({super.key, required this.playlist});

  @override
  State<XtreamCodePlaylistSettingsScreen> createState() =>
      _XtreamCodePlaylistSettingsScreenState();
}

class _XtreamCodePlaylistSettingsScreenState
    extends State<XtreamCodePlaylistSettingsScreen> {
  ApiResponse? _serverInfo;

  @override
  void initState() {
    super.initState();
    _loadServerInfo();
  }

  Future<void> _loadServerInfo() async {
    if (AppState.xtreamCodeRepository != null) {
      final info = await AppState.xtreamCodeRepository!.getPlayerInfo();
      if (mounted) {
        setState(() {
          _serverInfo = info;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        // Not selectable: that made the title a focus stop with no function.
        title: Text(
          context.loc.settings,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [],
      ),
      body: TvPageFocus(
        child: ListView(
        padding: settingsPagePadding(context),
        children: [
          StatusCardWidget(
              serverInfo: _serverInfo, playlist: widget.playlist),
          const SizedBox(height: 12),
          const GeneralSettingsWidget(),
          const SizedBox(height: 16),
          PlaylistInfoWidget(playlist: widget.playlist),
          const SizedBox(height: 16),
          SubscriptionInfoWidget(serverInfo: _serverInfo),
          const SizedBox(height: 16),
          if (_serverInfo?.serverInfo != null) ...[
            ServerInfoWidget(serverInfo: _serverInfo!),
            const SizedBox(height: 16),
          ],
        ],
      ),
      ),
    );
  }
}
