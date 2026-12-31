import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/widgets/tv/tv_page_focus.dart';

class InfoTileWidget extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  /// What "copy" puts on the clipboard when it differs from what is shown.
  /// Lets a tile display a masked credential while still copying the real one —
  /// otherwise the user silently walks away with `***` believing they have
  /// their URL.
  final String? copyValue;
  final Color? valueColor;
  final bool copyOnTap;

  const InfoTileWidget({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.copyValue,
    this.valueColor,
    this.copyOnTap = false,
  });

  @override
  Widget build(BuildContext context) {
    final tile = ListTile(
      leading: Icon(icon, color: Colors.grey[700]),
      title: Text(label, style: TextStyle(fontSize: AppThemes.tenFoot(context, 13))),
      subtitle: Text(
        value,
        style: TextStyle(color: valueColor),
      ),
      dense: true,
      onTap: copyOnTap
          ? () async {
              await Clipboard.setData(ClipboardData(text: copyValue ?? value));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(context.loc.copied_to_clipboard),
                    duration: const Duration(seconds: 2),
                  ),
                );
              }
            }
          : null,
    );
    // Without an action it still has to be a stop, or a remote could never
    // scroll the page down to it.
    return copyOnTap ? tile : TvReadable.row(child: tile);
  }
}