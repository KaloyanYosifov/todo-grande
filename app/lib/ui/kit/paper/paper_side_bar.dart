import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperSideBar(BuildContext context, TgSideBarProps p) {
  final c = KColors.of(context);
  return Material(
    type: MaterialType.transparency,
    child: Container(
      width: KLayout.sidebarWidth,
      decoration: BoxDecoration(
        color: c.surface,
        boxShadow: KShadow.side,
        image: const DecorationImage(
          image: AssetImage(KAssets.paper),
          repeat: ImageRepeat.repeat,
        ),
      ),
      child: Container(
        color: c.paperTint,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(KSpace.s4),
              child: Text(
                p.title,
                style: TextStyle(
                  fontSize: KTextSize.lg,
                  fontWeight: KWeight.bold,
                  color: c.text,
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  for (final item in p.items) _PaperNavTile(item: item),
                  ...p.sections,
                  if (p.actions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.all(KSpace.s3),
                      child: Wrap(
                        spacing: KSpace.s2,
                        runSpacing: KSpace.s2,
                        children: p.actions,
                      ),
                    ),
                ],
              ),
            ),
            for (final item in p.footerItems) _PaperNavTile(item: item),
            ...p.footer,
          ],
        ),
      ),
    ),
  );
}

class _PaperNavTile extends StatelessWidget {
  const _PaperNavTile({required this.item});

  final TgNavItem item;

  @override
  Widget build(BuildContext context) {
    final c = KColors.of(context);
    return Semantics(
      container: true,
      label: item.label,
      button: true,
      selected: item.selected,
      excludeSemantics: true,
      child: InkWell(
        onTap: item.onTap,
        child: Container(
          color: item.selected ? c.hover : null,
          padding: const EdgeInsets.symmetric(
            horizontal: KSpace.s4,
            vertical: KSpace.s2,
          ),
          child: Row(
            children: [
              Icon(
                item.icon,
                size: KTextSize.lg,
                color: item.selected ? c.primary : c.textMuted,
              ),
              const SizedBox(width: KSpace.s3),
              Expanded(
                child: Text(
                  item.label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.text),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
