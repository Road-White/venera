import 'package:flutter/material.dart';
import 'package:venera/components/components.dart' show Appbar, AppbarStyle;

/// Use the same toolbar implementation as Venera’s comic screens.
PreferredSizeWidget novelAppbar(BuildContext context, Widget title,
    {List<Widget>? actions}) => Appbar(
  title: title,
  style: AppbarStyle.shadow,
  leading: Navigator.of(context).canPop()
    ? IconButton(icon: const Icon(Icons.arrow_back),
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        onPressed: () => Navigator.maybePop(context))
    : const SizedBox.shrink(),
  actions: actions,
);

InputDecoration novelSearchDecoration(BuildContext context, String label) =>
  InputDecoration(
    labelText: label,
    prefixIcon: const Icon(Icons.search),
    filled: true,
    fillColor: Theme.of(context).colorScheme.surfaceContainer,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide.none),
  );

/// Cover placeholder follows the app theme rather than inventing book art.
class NovelCover extends StatelessWidget {
  const NovelCover({super.key, this.online = false});
  final bool online;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 40, height: 52,
      decoration: BoxDecoration(color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(8)),
      child: Icon(online ? Icons.menu_book_outlined : Icons.book_outlined,
        color: colors.onSecondaryContainer),
    );
  }
}
