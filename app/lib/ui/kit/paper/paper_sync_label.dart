import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperSyncLabel(BuildContext context, TgSyncLabelProps p) {
  final c = KColors.of(context);
  final color = switch (p.kind) {
    TgSyncKind.synced => c.success,
    TgSyncKind.syncing => c.info,
    TgSyncKind.offline || TgSyncKind.notSynced => c.warning,
    TgSyncKind.attention || TgSyncKind.error => c.danger,
  };
  final label = Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        key: const ValueKey('tg-sync-dot'),
        width: KSpace.s2,
        height: KSpace.s2,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: KSpace.s2),
      Flexible(
        child: Text(
          p.text,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: KTextSize.sm, color: c.textMuted),
        ),
      ),
    ],
  );
  return Semantics(
    container: true,
    label: p.text,
    button: p.onTap != null,
    liveRegion: true,
    excludeSemantics: true,
    child: p.onTap == null ? label : InkWell(onTap: p.onTap, child: label),
  );
}
