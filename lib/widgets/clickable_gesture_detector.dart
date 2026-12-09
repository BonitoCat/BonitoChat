import 'package:material_ui/material_ui.dart';

class ClickableGestureDetector extends StatelessWidget {
  final VoidCallback? onTap;
  final HitTestBehavior? behavior;
  final Widget? child;

  const ClickableGestureDetector({
    this.onTap,
    this.behavior,
    this.child,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(behavior: behavior, onTap: onTap, child: child),
    );
  }
}
