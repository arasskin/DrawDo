import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:native_datafriend/icare_store.dart';
import 'datafriend_widgets.dart' as df;
import 'task_checkbox.dart' show taskTextGap;

/// Friend content belongs above the global drawing tools, so its backdrop
/// filter blurs the actual home screen, including the tool and its picker.
class FriendViewOverlay extends StatefulWidget {
  const FriendViewOverlay({super.key, required this.child, required this.ink});
  final Widget child;
  final Widget ink;
  @override
  State<FriendViewOverlay> createState() => _FriendViewOverlayState();
}

class _FriendViewOverlayState extends State<FriendViewOverlay> {
  final _portal = OverlayPortalController()..show();
  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayChildBuilder: (context) => Positioned.fill(
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            IgnorePointer(child: widget.ink),
            const ScreenTopFade(),
          ],
        ),
      ),
    ),
    child: const SizedBox.shrink(),
  );
}

class ScreenTopFade extends StatelessWidget {
  const ScreenTopFade({super.key});
  @override
  Widget build(BuildContext context) => Positioned(
    top: 0,
    left: 0,
    right: 0,
    height: MediaQuery.viewPaddingOf(context).top,
    child: const IgnorePointer(
      child: DecoratedBox(
        key: ValueKey('screen-top-fade'),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.white, Color(0x00FFFFFF)],
          ),
        ),
      ),
    ),
  );
}

/// Both the list and its ink use the author's content coordinates. Screen height
/// only determines the visible amount; neither axis is stretched independently.
class FriendContent extends StatelessWidget {
  const FriendContent({super.key, required this.store, required this.child});
  final IcareStore store;
  final Widget child;
  @override
  Widget build(BuildContext context) => df.widget(
    store,
    [
      [0, Attribute.mainListWidth, const QueryVariable(0)],
      [0, Attribute.mainListTopInset, const QueryVariable(1)],
      [0, Attribute.mainListTextScale, const QueryVariable(2)],
    ],
    (rows) {
      final row = rows.isEmpty ? null : rows.first;
      return FriendContentViewport(
        sourceWidth: (row?[Attribute.mainListWidth] as num?)?.toDouble(),
        sourceTopInset: (row?[Attribute.mainListTopInset] as num?)?.toDouble(),
        sourceTextScale: (row?[Attribute.mainListTextScale] as num?)
            ?.toDouble(),
        child: child,
      );
    },
  );
}

class FriendContentViewport extends StatelessWidget {
  const FriendContentViewport({
    super.key,
    this.sourceWidth,
    this.sourceTopInset,
    this.sourceTextScale,
    required this.child,
  });
  final double? sourceWidth, sourceTopInset, sourceTextScale;
  final Widget child;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final media = MediaQuery.of(context);
      final width =
          sourceWidth != null && sourceWidth!.isFinite && sourceWidth! > 0
          ? sourceWidth!
          : constraints.maxWidth;
      // Fit the 40px margin, 48px checkbox, text gap and 200px text.
      // Leave room for a fixed-size heart even when its author has a tiny phone.
      final scale = math.min(
        constraints.maxWidth / width,
        (constraints.maxWidth - 44) / (288 + taskTextGap),
      );
      final layoutWidth = constraints.maxWidth / scale;
      final top = sourceTopInset ?? media.viewPadding.top;
      final originY = media.viewPadding.top - top * scale;
      final size = Size(width, (constraints.maxHeight - originY) / scale);
      final padding = EdgeInsets.only(
        top: top,
        bottom: media.viewPadding.bottom / scale,
      );
      return ClipRect(
        child: Transform.translate(
          offset: Offset(0, originY),
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: layoutWidth,
            maxWidth: layoutWidth,
            minHeight: size.height,
            maxHeight: size.height,
            child: Transform.scale(
              key: const ValueKey('friend-content-scale'),
              scale: scale,
              alignment: Alignment.topLeft,
              child: MediaQuery(
                data: media.copyWith(
                  size: size,
                  padding: padding,
                  viewPadding: padding,
                  viewInsets: EdgeInsets.zero,
                  textScaler: sourceTextScale == null
                      ? media.textScaler
                      : TextScaler.linear(sourceTextScale!),
                ),
                child: _FriendScale(scale: scale, child: child),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _FriendScale extends InheritedWidget {
  const _FriendScale({required this.scale, required super.child});
  final double scale;
  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FriendScale>()?.scale ?? 1;
  @override
  bool updateShouldNotify(_FriendScale oldWidget) => scale != oldWidget.scale;
}

/// Keep a comfortable 44px heart target even on a narrower viewing phone.
class FriendHeartButton extends StatelessWidget {
  const FriendHeartButton({
    super.key,
    required this.liked,
    required this.onPressed,
  });
  final bool liked;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final scale = _FriendScale.of(context);
    return SizedBox.square(
      dimension: 44 / scale,
      child: IconButton(
        tooltip: liked ? 'Unlike task' : 'Like task',
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tightFor(
          width: 44 / scale,
          height: 44 / scale,
        ),
        style: IconButton.styleFrom(
          overlayColor: Colors.transparent,
          minimumSize: Size.square(44 / scale),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: TweenAnimationBuilder<double>(
          tween: Tween(begin: liked ? 1.0 : 0.0, end: liked ? 1.0 : 0.0),
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeInOutCubic,
          builder: (context, progress, _) => SizedBox.square(
            dimension: 26 / scale,
            child: Stack(
              children: [
                if (progress < 1)
                  Icon(
                    Icons.favorite_border,
                    size: 26 / scale,
                    color: Color.lerp(Colors.red, Colors.pink, progress),
                  ),
                if (liked || progress > 0)
                  ClipPath(
                    key: const ValueKey('heart-diagonal-fill'),
                    clipper: _HeartFillClipper(progress),
                    child: Icon(
                      Icons.favorite,
                      size: 26 / scale,
                      color: Colors.pink,
                    ),
                  ),
              ],
            ),
          ),
        ),
        onPressed: onPressed,
      ),
    );
  }
}

/// Sweep the fill perpendicular to the bottom-left / top-right diagonal.
class _HeartFillClipper extends CustomClipper<Path> {
  const _HeartFillClipper(this.progress);
  final double progress;
  @override
  Path getClip(Size size) {
    final travel = (size.width + size.height) * progress;
    return Path()
      ..moveTo(0, size.height - travel)
      ..lineTo(travel, size.height)
      ..lineTo(0, size.height)
      ..close();
  }

  @override
  bool shouldReclip(_HeartFillClipper oldClipper) =>
      progress != oldClipper.progress;
}
