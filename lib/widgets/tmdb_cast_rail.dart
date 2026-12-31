import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/fichas_icons.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';

/// A horizontal rail of circular actor avatars (TMDb `t/p/w185` profile photo,
/// name + character). Shared by the movie/series detail screens, the
/// global-search detail sheet and the pause panel.
///
/// Presentational only: it filters out unnamed credits, caps the count, and
/// renders [SizedBox.shrink] when nothing is left, so callers can drop it in
/// under their own "Cast" header without a second emptiness guard.
///
/// Colours default to the ambient [RensiTone], so the rail reads correctly on
/// dark and light surfaces; pass explicit ones over a video or a backdrop.
class TmdbCastRail extends StatelessWidget {
  const TmdbCastRail({
    super.key,
    required this.cast,
    this.height,
    this.sidePadding = 0,
    this.maxCount = 20,
    this.nameColor,
    this.characterColor,
    this.onActorTap,
  });

  final List<TmdbCredit> cast;

  /// Null = what the avatars and two lines of text need.
  final double? height;
  final double sidePadding;
  final int maxCount;

  /// Actor-name colour. Null → the ambient primary tone.
  final Color? nameColor;

  /// Character-name colour. Null → the ambient secondary tone.
  final Color? characterColor;

  /// Invoked with the tapped cast member. When null the avatars are inert and
  /// (crucially on TV) non-focusable, so they aren't dead focus targets.
  final ValueChanged<TmdbCredit>? onActorTap;

  static const double _itemWidth = 96;

  @override
  Widget build(BuildContext context) {
    final members =
        cast.where((c) => c.name.isNotEmpty).take(maxCount).toList();
    if (members.isEmpty) return const SizedBox.shrink();

    final t = RensiType.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final ring = RensiFocusSpec.reserveOf(context);
    final diameter = RensiFormFactor.of(context).isTv ? 64.0 : 72.0;
    double line(TextStyle s) => scaler.scale(s.fontSize!) * s.height!;

    return SizedBox(
      height: height ??
          diameter + ring * 2 + 6 + line(t.label) + line(t.caption) + 2,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: sidePadding),
        itemExtent: _itemWidth,
        itemCount: members.length,
        itemBuilder: (context, i) => _CastAvatar(
          member: members[i],
          diameter: diameter,
          nameColor: nameColor,
          characterColor: characterColor,
          onActorTap: onActorTap,
        ),
      ),
    );
  }
}

class _CastAvatar extends StatelessWidget {
  const _CastAvatar({
    required this.member,
    required this.diameter,
    this.nameColor,
    this.characterColor,
    this.onActorTap,
  });

  final TmdbCredit member;
  final double diameter;
  final Color? nameColor;
  final Color? characterColor;
  final ValueChanged<TmdbCredit>? onActorTap;

  @override
  Widget build(BuildContext context) {
    final photo = member.profileUrl;
    final picture = ClipOval(
      child: SizedBox.square(
        dimension: diameter,
        child: photo == null
            ? _fallback(context)
            : CachedNetworkImage(
                imageUrl: photo,
                fit: BoxFit.cover,
                memCacheWidth:
                    (diameter * MediaQuery.devicePixelRatioOf(context)).round(),
                placeholder: (context, _) => _fallback(context),
                errorWidget: (context, _, __) => _fallback(context),
              ),
      ),
    );

    final tap = onActorTap;
    if (tap == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [picture, const SizedBox(height: 6), _names(context)],
      );
    }
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: RensiFocusable(
        kind: RensiFocusKind.ring,
        circle: true,
        onPressed: () => tap(member),
        semanticLabel: member.name,
        footer: Builder(
            builder: (context) => Padding(
                  padding: EdgeInsetsDirectional.only(
                      top: 2, start: RensiFocusSpec.reserveOf(context)),
                  child: ExcludeSemantics(child: _names(context)),
                )),
        child: picture,
      ),
    );
  }

  Widget _names(BuildContext context) {
    final t = RensiType.of(context);
    final tone = RensiTone.of(context);
    final character = member.character;
    return SizedBox(
      width: TmdbCastRail._itemWidth - 10,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            member.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: (tone.focused ? t.label.weight(700) : t.label)
                .copyWith(color: nameColor ?? tone.primary),
          ),
          if (character != null && character.isNotEmpty)
            Text(
              character,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.caption.copyWith(color: characterColor ?? tone.secondary),
            ),
        ],
      ),
    );
  }

  Widget _fallback(BuildContext context) {
    final c = RensiColors.of(context);
    return ColoredBox(
      color: c.surface2,
      child: Icon(DetailIcons.actor, color: c.text3, size: diameter * 0.45),
    );
  }
}
