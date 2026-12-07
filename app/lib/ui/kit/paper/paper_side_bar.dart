import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperSideBar(BuildContext context, TgSideBarProps p) {
  final c = KColors.of(context);
  final line = BorderSide(color: c.border);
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
            Container(
              padding: const EdgeInsets.all(KSpace.s5),
              decoration: BoxDecoration(border: Border(bottom: line)),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: c.chalkBg,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Icon(Icons.check, size: 18, color: c.chalkGreen),
                  ),
                  const SizedBox(width: KSpace.s3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.title,
                          style: TextStyle(
                            fontSize: KTextSize.lg,
                            fontWeight: KWeight.bold,
                            color: c.text,
                          ),
                        ),
                        if (p.subtitle != null)
                          Text(
                            p.subtitle!,
                            style: TextStyle(
                              fontSize: KTextSize.xs,
                              color: c.textMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: KSpace.s2),
                children: [
                  for (final item in p.items) _PaperNavTile(item: item),
                  for (final g in p.navGroups) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: KSpace.s3,
                        vertical: KSpace.s2,
                      ),
                      child: Divider(height: 1, color: c.border),
                    ),
                    Semantics(
                      header: true,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          KSpace.s5,
                          KSpace.s2,
                          KSpace.s4,
                          KSpace.s1,
                        ),
                        child: Text(
                          g.title,
                          style: TextStyle(
                            fontSize: KTextSize.sm,
                            color: c.textMuted,
                          ),
                        ),
                      ),
                    ),
                    for (final item in g.items) _PaperNavTile(item: item),
                  ],
                  ...p.sections,
                  if (p.actions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.all(KSpace.s5),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, a) in p.actions.indexed) ...[
                            if (i > 0) const SizedBox(height: KSpace.s2),
                            a,
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.only(top: KSpace.s2),
              decoration: BoxDecoration(border: Border(top: line)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final item in p.footerItems) _PaperNavTile(item: item),
                  ...p.footer,
                ],
              ),
            ),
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
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: KSpace.s3, vertical: 1),
        child: Material(
          color: item.selected ? c.hover : Colors.transparent,
          borderRadius: BorderRadius.circular(KRadius.md),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: item.onTap,
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: KSpace.s3),
              child: Row(
                children: [
                  if (item.icon != null) ...[
                    Icon(
                      item.icon,
                      size: KTextSize.xl,
                      color: item.selected ? c.text : c.textMuted,
                    ),
                    const SizedBox(width: KSpace.s4),
                  ],
                  Expanded(
                    child: Text(
                      item.label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.text,
                        fontWeight: item.selected ? KWeight.bold : null,
                      ),
                    ),
                  ),
                  if (item.shortcut != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      decoration: BoxDecoration(
                        color: c.control,
                        borderRadius: BorderRadius.circular(KRadius.sm),
                      ),
                      child: Text(
                        item.shortcut!,
                        style: TextStyle(
                          fontSize: KTextSize.xs,
                          color: c.textMuted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
