import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Observes swipes without competing with scrolling, navigation or drawing.
class KeyboardSwipeDismiss extends StatefulWidget {
  const KeyboardSwipeDismiss({super.key, required this.child});
  final Widget child;

  @override
  State<KeyboardSwipeDismiss> createState() => _KeyboardSwipeDismissState();
}

class _KeyboardSwipeDismissState extends State<KeyboardSwipeDismiss> {
  final _starts = <int, Offset>{};
  FocusNode? _focus;

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (event) {
      if (_starts.isEmpty) _focus = FocusManager.instance.primaryFocus;
      _starts[event.pointer] = event.position;
    },
    onPointerMove: (event) {
      final start = _starts[event.pointer];
      if (start != null && (event.position - start).distance > kTouchSlop) {
        if (_focus?.hasFocus ?? false) _focus!.unfocus();
        _focus = null;
      }
    },
    onPointerUp: (event) => _starts.remove(event.pointer),
    onPointerCancel: (event) => _starts.remove(event.pointer),
    child: widget.child,
  );
}
