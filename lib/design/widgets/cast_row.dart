import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../models/media.dart';
import '../colors.dart';
import '../typography.dart';

class CastRow extends StatelessWidget {
  const CastRow({super.key, required this.members, required this.gutter});

  final List<CastMember> members;
  final double gutter;

  @override
  Widget build(BuildContext context) {
    if (members.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 20, gutter, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Cast', style: VesperType.sectionTitle),
          const SizedBox(height: 14),
          SizedBox(
            height: 128,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: members.length,
              separatorBuilder: (context, index) => const SizedBox(width: 18),
              itemBuilder: (context, index) => _CastAvatar(member: members[index]),
            ),
          ),
        ],
      ),
    );
  }
}

class _CastAvatar extends StatelessWidget {
  const _CastAvatar({required this.member});

  final CastMember member;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 84,
      child: Column(
        children: [
          ClipOval(
            child: SizedBox(
              width: 72,
              height: 72,
              child: member.photoUrl == null
                  ? const ColoredBox(
                      color: VesperColors.surfaceRaised,
                      child: Icon(Icons.person_rounded, color: VesperColors.textTertiary),
                    )
                  : CachedNetworkImage(
                      imageUrl: member.photoUrl!,
                      fit: BoxFit.cover,
                      placeholder: (context, _) =>
                          const ColoredBox(color: VesperColors.surfaceRaised),
                      errorWidget: (context, _, error) => const ColoredBox(
                        color: VesperColors.surfaceRaised,
                        child: Icon(Icons.person_rounded, color: VesperColors.textTertiary),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            member.name,
            style: VesperType.label.copyWith(color: VesperColors.textPrimary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
          if (member.character != null && member.character!.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              member.character!,
              style: VesperType.meta.copyWith(fontSize: 11),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
    );
  }
}
