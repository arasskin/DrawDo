import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Shared presentation for brief, non-blocking confirmations throughout iCare.
abstract final class AppNotice {
  static void show(
    BuildContext context,
    String message, {
    String? subtitle,
    VoidCallback? onTap,
  }) {
    final host = context.findAncestorStateOfType<_AppNoticeHostState>();
    assert(host != null, 'AppNotice requires an AppNoticeHost above the page.');
    host?.show(message, subtitle: subtitle, onTap: onTap);
  }

  static Future<void> copyId(BuildContext context, String id) async {
    try {
      await Clipboard.setData(ClipboardData(text: id));
      if (!context.mounted) return;
      final preview = id.length > 12 ? '${id.substring(0, 12)}…' : id;
      show(context, 'Copied $preview');
    } on PlatformException {
      if (context.mounted) show(context, 'Couldn’t copy ID');
    }
  }
}

/// One shared notice above the app. Confirmations pass taps through; notices
/// with an action can be tapped to open their destination.
class AppNoticeHost extends StatefulWidget {
  const AppNoticeHost({super.key, required this.child});
  final Widget child;

  @override
  State<AppNoticeHost> createState() => _AppNoticeHostState();
}

class _AppNoticeHostState extends State<AppNoticeHost>
    with SingleTickerProviderStateMixin {
  String? _message;
  String? _subtitle;
  VoidCallback? _onTap;
  Timer? _timer;
  late final AnimationController _animation;
  late final CurvedAnimation _ease;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _animation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _ease = CurvedAnimation(parent: _animation, curve: Curves.easeOutCubic);
    _slide = Tween(
      begin: const Offset(0, -.2),
      end: Offset.zero,
    ).animate(_ease);
  }

  void show(String message, {String? subtitle, VoidCallback? onTap}) {
    _timer?.cancel();
    setState(() {
      _message = message;
      _subtitle = subtitle;
      _onTap = onTap;
    });
    _animation.forward();
    _timer = Timer(const Duration(seconds: 2), () {
      _animation.reverse().then((_) {
        if (mounted && _animation.isDismissed) setState(() => _message = null);
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ease.dispose();
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      if (_message != null)
        Positioned(
          top: MediaQuery.viewPaddingOf(context).top + 6,
          left: 16,
          right: 16,
          child: IgnorePointer(
            ignoring: _onTap == null,
            child: Center(
              child: FadeTransition(
                opacity: _ease,
                child: SlideTransition(
                  position: _slide,
                  child: Semantics(
                    liveRegion: true,
                    button: _onTap != null,
                    child: GestureDetector(
                      onTap: _onTap == null
                          ? null
                          : () {
                              final open = _onTap;
                              _timer?.cancel();
                              _animation.stop();
                              setState(() => _message = null);
                              open?.call();
                            },
                      child: Material(
                        key: const ValueKey('app-notice'),
                        elevation: 0,
                        color: const Color(0xFFF7F7F3),
                        shape: const StadiumBorder(
                          side: BorderSide(color: Color(0xFFDDDDD6)),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _message!,
                                textAlign: TextAlign.center,
                                maxLines: _subtitle == null ? 2 : 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontFamily: 'CupertinoSystemText',
                                  fontFamilyFallback: [],
                                  fontSize: 14,
                                  fontWeight: FontWeight.w400,
                                  color: Color(0xFF55554F),
                                ),
                              ),
                              if (_subtitle != null)
                                Text(
                                  _subtitle!,
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontFamily: 'CupertinoSystemText',
                                    fontFamilyFallback: [],
                                    fontSize: 12,
                                    color: Color(0xFF55554F),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
