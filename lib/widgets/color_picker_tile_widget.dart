import 'package:flutter/material.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

class ColorPickerTileWidget extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color color;
  final ValueChanged<Color> onChanged;

  const ColorPickerTileWidget({
    super.key,
    required this.title,
    required this.icon,
    required this.color,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: Icon(icon, size: 20),
      title: Text(
        title,
        style: const TextStyle(fontSize: AppThemes.labelSize, fontWeight: FontWeight.w500),
      ),
      trailing: FocusHighlight(
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: () => _showColorPickerDialog(context),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: Theme.of(context).colorScheme.outline,
                width: 1.5,
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showColorPickerDialog(BuildContext context) {
    final colors = [
      Colors.white,
      Colors.black,
      Colors.red,
      Colors.green,
      Colors.blue,
      Colors.yellow,
      Colors.orange,
      Colors.purple,
      const Color(0xaa000000),
      const Color(0x80000000),
      const Color(0x40000000),
    ];

    // By value: a stored colour is never `==` to a MaterialColor swatch, so the
    // dialog opened with nothing marked and nothing focused.
    bool same(Color c) => c.toARGB32() == color.toARGB32();
    final focused = colors.firstWhere(same, orElse: () => colors.first);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.loc.pick_color),
        content: SizedBox(
          width: 320,
          child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: colors
              .map(
                (c) => FocusHighlight(
                  borderRadius: BorderRadius.circular(8),
                  child: InkWell(
                    autofocus: c == focused,
                    borderRadius: BorderRadius.circular(8),
                    onTap: () {
                      onChanged(c);
                      Navigator.pop(ctx);
                    },
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: c,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: same(c)
                              ? Theme.of(context).primaryColor
                              : Colors.grey,
                          width: same(c) ? 3 : 1,
                        ),
                      ),
                    ),
                  ),
                ),
              )
              .toList(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(context.loc.cancel),
          ),
        ],
      ),
    );
  }
}
