import 'package:flutter/material.dart';

import '../colors.dart';

class ImdbBadge extends StatelessWidget {
  const ImdbBadge({super.key, required this.rating, this.compact = false});

  final double rating;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 6, vertical: compact ? 1 : 2),
      decoration: BoxDecoration(
        color: VesperColors.imdbBadge,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'IMDb',
            style: TextStyle(
              color: Colors.black,
              fontWeight: FontWeight.w800,
              fontSize: compact ? 9 : 11,
              height: 1,
            ),
          ),
          SizedBox(width: compact ? 3 : 4),
          Text(
            rating.toStringAsFixed(1),
            style: TextStyle(
              color: Colors.black,
              fontWeight: FontWeight.w700,
              fontSize: compact ? 9 : 11,
              height: 1,
            ),
          ),
        ],
      ),
    );
  }
}
