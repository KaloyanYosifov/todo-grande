import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperAlert(BuildContext context, TgAlertProps p) {
  final c = KColors.of(context);
  final color = p.tone == TgTone.neutral ? c.text : paperToneColor(c, p.tone);
  return Container(
    width: double.infinity,
    padding: const EdgeInsets.all(KSpace.s3),
    decoration: BoxDecoration(
      color: p.tone == TgTone.warning ? c.warningBg : c.surfaceRaised,
      border: Border(left: BorderSide(color: color, width: 3)),
    ),
    child: Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            p.message,
            style: TextStyle(color: color, fontWeight: KWeight.medium),
          ),
          if (p.actions.isNotEmpty) ...[
            const SizedBox(height: KSpace.s2),
            Wrap(
              spacing: KSpace.s2,
              runSpacing: KSpace.s2,
              children: p.actions,
            ),
          ],
        ],
      ),
    ),
  );
}
