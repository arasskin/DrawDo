import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:native_datafriend/icare_store.dart';
import 'datafriend_widgets.dart' as df;
import 'friend_icons.dart';
import 'instrument_picker.dart' show shiftCursorForKeyboard;

// Use the label's inherited typography in the editor, too. TextField otherwise
// inherits bodyLarge, which changes letter spacing and line height at dismissal.
const friendNameTextStyle = TextStyle(
  fontFamily: 'CupertinoSystemText',
  fontFamilyFallback: [],
  fontSize: 19,
  fontWeight: FontWeight.normal,
  color: Color(0xFF343430),
);
const _nameCursorWidth = 2.0;
// RenderEditable reserves one additional pixel beside its cursor. Give it that
// space outside the label width so centered text and wrapping stay identical.
const _nameCaretSpace = _nameCursorWidth + 1.0;

/// Keeps the editor attached to the actual canvas tile, including while the
/// canvas scrolls to make room for the keyboard.
class FriendEditorAnchor extends StatefulWidget {
  const FriendEditorAnchor({
    super.key,
    required this.store,
    required this.friendId,
    required this.iconKey,
    required this.nameKey,
    required this.scrollController,
    required this.onOpen,
    required this.onClose,
    required this.child,
  });
  final IcareStore store;
  final int friendId;
  final GlobalKey iconKey, nameKey;
  final ScrollController scrollController;
  final VoidCallback onOpen, onClose;
  final Widget child;

  @override
  State<FriendEditorAnchor> createState() => _FriendEditorAnchorState();
}

class _FriendEditorAnchorState extends State<FriendEditorAnchor> {
  final _link = LayerLink();
  bool _editing = false;

  Rect _rect(GlobalKey key) {
    final box = key.currentContext!.findRenderObject()! as RenderBox;
    final source = context.findRenderObject()! as RenderBox;
    return source.globalToLocal(box.localToGlobal(Offset.zero)) & box.size;
  }

  Future<void> _open() async {
    if (_editing) return;
    final icon = _rect(widget.iconKey);
    final name = _rect(widget.nameKey);
    widget.onOpen();
    HapticFeedback.selectionClick();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _editing = true);
    final route = _FriendEditorRoute(
      FriendEditor(
        store: widget.store,
        friendId: widget.friendId,
        link: _link,
        iconRect: icon,
        nameRect: name,
        nameStyle: DefaultTextStyle.of(
          widget.nameKey.currentContext!,
        ).style.merge(friendNameTextStyle).copyWith(inherit: false),
        sourceContext: context,
        scrollController: widget.scrollController,
      ),
      onDismissed: _restoreSource,
    );
    try {
      await Navigator.of(context).push(route);
      // Keep this session alive for its exit animation, not just until pop.
      await route.completed;
    } finally {
      _restoreSource();
    }
  }

  void _restoreSource() {
    if (!mounted || !_editing) return;
    setState(() => _editing = false);
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) => CompositedTransformTarget(
    link: _link,
    child: GestureDetector(
      onLongPress: _open,
      behavior: HitTestBehavior.opaque,
      child: TickerMode(
        enabled: !_editing,
        child: Opacity(opacity: _editing ? 0 : 1, child: widget.child),
      ),
    ),
  );
}

/// Keep the space revealed while editing. Removing it with the keyboard would
/// clamp the canvas back up during layout, bypassing its ink scroll listeners.
class FriendCanvasKeyboardSpace extends StatefulWidget {
  const FriendCanvasKeyboardSpace({
    super.key,
    required this.controller,
    required this.child,
  });
  final ScrollController controller;
  final Widget child;
  @override
  State<FriendCanvasKeyboardSpace> createState() =>
      _FriendCanvasKeyboardSpaceState();
}

class _FriendCanvasKeyboardSpaceState extends State<FriendCanvasKeyboardSpace> {
  // A restored viewport needs enough space on its very first layout, too.
  late double _space = math.max(0, widget.controller.initialScrollOffset);

  @override
  Widget build(BuildContext context) {
    _space = math.max(_space, MediaQuery.viewInsetsOf(context).bottom);
    return Padding(
      padding: EdgeInsets.only(bottom: _space),
      child: widget.child,
    );
  }
}

class _FriendEditorRoute extends PopupRoute<void> {
  _FriendEditorRoute(this.editor, {required this.onDismissed});
  final FriendEditor editor;
  final VoidCallback onDismissed;

  @override
  void install() {
    super.install();
    animation!.addStatusListener(_statusChanged);
  }

  void _statusChanged(AnimationStatus status) {
    // Restore in the animation tick that removes the overlay. Waiting for
    // completed alone is a frame too late and leaves the name briefly blank.
    if (status == AnimationStatus.dismissed) onDismissed();
  }

  @override
  void dispose() {
    animation!.removeStatusListener(_statusChanged);
    super.dispose();
  }

  @override
  Duration get transitionDuration => const Duration(milliseconds: 200);
  @override
  bool get barrierDismissible => true;
  @override
  Color? get barrierColor => null;
  @override
  String get barrierLabel => 'Close friend editor';
  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => editor;
}

class FriendEditor extends StatefulWidget {
  const FriendEditor({
    super.key,
    required this.store,
    required this.friendId,
    required this.link,
    required this.iconRect,
    required this.nameRect,
    required this.nameStyle,
    required this.sourceContext,
    required this.scrollController,
  });
  final IcareStore store;
  final int friendId;
  final LayerLink link;
  final Rect iconRect, nameRect;
  final TextStyle nameStyle;
  final BuildContext sourceContext;
  final ScrollController scrollController;
  @override
  State<FriendEditor> createState() => _FriendEditorState();
}

class _FriendEditorState extends State<FriendEditor>
    with WidgetsBindingObserver {
  late final _name = TextEditingController(
    text: widget.store.read(widget.friendId, 'name') as String? ?? '',
  );
  final _focus = FocusNode();
  bool _closing = false;
  late double _ribbonAbove;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final source = widget.sourceContext.findRenderObject() as RenderBox?;
    final top = source?.localToGlobal(widget.iconRect.topLeft).dy ?? 0;
    _ribbonAbove = (top - MediaQuery.paddingOf(context).top - 30).clamp(
      0.0,
      192.0,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focus.addListener(_focusChanged);
    _name.addListener(_revealName);
  }

  void _focusChanged() {
    if (_focus.hasFocus) _revealName();
  }

  @override
  void didChangeMetrics() => _revealName();

  void _revealName() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _closing ||
          !_focus.hasFocus ||
          !widget.sourceContext.mounted ||
          !widget.scrollController.hasClients) {
        return;
      }
      final view = View.of(context);
      final keyboard = view.viewInsets.bottom / view.devicePixelRatio;
      if (keyboard <= 0) return;
      final box = widget.sourceContext.findRenderObject()! as RenderBox;
      // The label reserves 70 points for three lines. Only the actual text
      // needs clearance; that empty space must not push an already visible name.
      final text = TextPainter(
        text: TextSpan(
          text: _name.text.isEmpty ? ' ' : _name.text,
          style: widget.nameStyle,
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        textAlign: TextAlign.center,
        maxLines: 3,
      )..layout(maxWidth: widget.nameRect.width);
      final bottom = box
          .localToGlobal(
            widget.nameRect.topLeft +
                Offset(0, math.min(widget.nameRect.height, text.height)),
          )
          .dy;
      text.dispose();
      final visibleBottom =
          view.physicalSize.height / view.devicePixelRatio - keyboard - 16;
      final delta = bottom - visibleBottom;
      if (delta <= .5) return;
      final scroll = widget.scrollController;
      final target = (scroll.offset + delta).clamp(
        scroll.position.minScrollExtent,
        scroll.position.maxScrollExtent,
      );
      // Insets already follow the system keyboard animation. Applying its
      // current clearance directly avoids restarting a second, trailing tween.
      // Use jumpTo so both the canvas and the global ink receive the offset.
      final shift = scroll.offset - target;
      if (shift.abs() <= .5) return;
      scroll.jumpTo(target);
      shiftCursorForKeyboard(widget.sourceContext, shift);
    });
  }

  void _dismiss() {
    if (_closing) return;
    _closing = true;
    _focus.unfocus();
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focus.removeListener(_focusChanged);
    _name.removeListener(_revealName);
    _focus.dispose();
    _name.dispose();
    super.dispose();
  }

  Widget _at(Offset offset, Widget child) => Positioned(
    left: 0,
    top: 0,
    child: CompositedTransformFollower(
      link: widget.link,
      showWhenUnlinked: false,
      offset: offset,
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _dismiss,
          child: const SizedBox.expand(),
        ),
      ),
      _at(
        Offset(
          widget.iconRect.center.dx - 144,
          widget.iconRect.top - _ribbonAbove - 8,
        ),
        SizedBox(
          width: 288,
          height: _ribbonAbove + 96,
          child: df.widget(widget.store, widget.store.assetsQuery(), (assets) {
            final names = [
              for (final row in assets) row[Attribute.asset] as String,
            ];
            final current =
                widget.store.read(widget.friendId, 'asset') as String?;
            final sets = friendIconSets(names, current);
            return _IconRibbon(
              key: ValueKey(sets.map((s) => s.assets.join('|')).join('/')),
              sets: sets,
              selected: current,
              above: _ribbonAbove,
              onClose: _dismiss,
              onSelected: (asset) =>
                  widget.store.chooseAsset(widget.friendId, asset),
            );
          }, orderBy: Attribute.order),
        ),
      ),
      _at(
        widget.nameRect.topLeft,
        SizedBox(
          width: widget.nameRect.width + _nameCaretSpace,
          height: widget.nameRect.height,
          child: Material(
            type: MaterialType.transparency,
            child: TextField(
              key: const ValueKey('friend-editor-name'),
              controller: _name,
              focusNode: _focus,
              textAlign: TextAlign.center,
              textInputAction: TextInputAction.done,
              autocorrect: false,
              enableSuggestions: false,
              minLines: 1,
              maxLines: 3,
              scrollPadding: EdgeInsets.zero,
              style: widget.nameStyle,
              strutStyle: StrutStyle.disabled,
              cursorWidth: _nameCursorWidth,
              decoration: const InputDecoration(
                hintText: 'Name',
                border: InputBorder.none,
                isCollapsed: true,
                contentPadding: EdgeInsets.zero,
                filled: false,
              ),
              onChanged: (name) =>
                  widget.store.renameFriend(widget.friendId, name),
              onSubmitted: (name) {
                // Retain the existing explicit empty-name removal gesture.
                if (name.isEmpty) widget.store.removeFriend(widget.friendId);
                _dismiss();
              },
              onTapOutside: (_) => _focus.unfocus(),
            ),
          ),
        ),
      ),
    ],
  );
}

class _IconRibbon extends StatefulWidget {
  const _IconRibbon({
    super.key,
    required this.sets,
    required this.selected,
    required this.above,
    required this.onSelected,
    required this.onClose,
  });
  final VoidCallback onClose;
  final List<FriendIconSet> sets;
  final String? selected;
  final double above;
  final ValueChanged<String> onSelected;
  @override
  State<_IconRibbon> createState() => _IconRibbonState();
}

class _IconRibbonState extends State<_IconRibbon> {
  late int _set = math.max(
    0,
    widget.sets.indexWhere((s) => s.assets.contains(widget.selected)),
  );
  late final _pages = PageController(
    viewportFraction: 1 / 3,
    initialPage: _set,
  );
  late final _variants = [
    for (final s in widget.sets)
      math.max(0, s.assets.indexOf(widget.selected ?? '')),
  ];

  void _select() {
    widget.onSelected(widget.sets[_set].assets[_variants[_set]]);
    HapticFeedback.selectionClick();
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entrance = ModalRoute.of(context)!.animation!;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: -18,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: FadeTransition(
              opacity: entrance,
              child: Text(
                widget.sets[_set].label,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, color: Color(0xFF888880)),
              ),
            ),
          ),
        ),
        ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => const LinearGradient(
            colors: [
              Colors.transparent,
              Colors.black,
              Colors.black,
              Colors.transparent,
            ],
            stops: [0, .3, .7, 1],
          ).createShader(rect),
          child: PageView.builder(
            key: const ValueKey('friend-icon-ribbon'),
            controller: _pages,
            itemCount: widget.sets.length,
            onPageChanged: (index) {
              setState(() => _set = index);
              _select();
            },
            itemBuilder: (context, index) => AnimatedBuilder(
              animation: Listenable.merge([_pages, entrance]),
              builder: (context, _) {
                final page =
                    _pages.hasClients && _pages.position.hasContentDimensions
                    ? _pages.page ?? _pages.initialPage.toDouble()
                    : _pages.initialPage.toDouble();
                final progress = Curves.easeOutCubic.transform(entrance.value);
                return Transform.translate(
                  offset: Offset((page - index) * 96 * (1 - progress), 0),
                  child: _VariantColumn(
                    key: ValueKey(widget.sets[index].id),
                    set: widget.sets[index],
                    initialIndex: _variants[index],
                    above: widget.above,
                    distance: (page - index).abs().clamp(0.0, 1.0),
                    entrance: progress,
                    onClose: widget.onClose,
                    active: index == _set,
                    onActivate: () => _pages.animateToPage(
                      index,
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                    ),
                    onSelected: (variant) {
                      _variants[index] = variant;
                      if (index == _set) _select();
                    },
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// Variants approach the selected position from above, keeping the name clear.
/// Cycling lets the first variant have visible neighbors too.
class _VariantColumn extends StatefulWidget {
  const _VariantColumn({
    super.key,
    required this.set,
    required this.initialIndex,
    required this.above,
    required this.distance,
    required this.entrance,
    required this.active,
    required this.onActivate,
    required this.onSelected,
    required this.onClose,
  });
  final FriendIconSet set;
  final int initialIndex;
  final double above, distance, entrance;
  final bool active;
  final VoidCallback onActivate, onClose;
  final ValueChanged<int> onSelected;
  @override
  State<_VariantColumn> createState() => _VariantColumnState();
}

class _VariantColumnState extends State<_VariantColumn> {
  static const _step = 96.0;
  late int _current = widget.set.assets.length * 1000 + widget.initialIndex;
  late final _scroll = ScrollController(initialScrollOffset: _current * _step)
    ..addListener(_changed);
  void _changed() {
    final next = (_scroll.offset / _step).round();
    if (next != _current) {
      _current = next;
      widget.onSelected(next % widget.set.assets.length);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _scroll,
    builder: (context, _) {
      final page = _scroll.hasClients
          ? _scroll.offset / _step
          : _current.toDouble();
      return ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            Colors.black,
            Colors.black,
            Colors.transparent,
          ],
          // Keep the selected 80 px icon fully visible; the last 8 px of its
          // 96 px slot fade items that are travelling below the selection.
          stops: [0, .22, 1 - 8 / rect.height, 1],
        ).createShader(rect),
        child: ListView.builder(
          key: ValueKey('friend-icon-variants-${widget.set.id}'),
          controller: _scroll,
          physics: widget.active
              ? const _IconSnapPhysics()
              : const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.only(top: widget.above),
          itemExtent: _step,
          cacheExtent: 0,
          itemCount: widget.set.assets.length * 2001,
          itemBuilder: (context, index) {
            final delta = (index - page).abs();
            final isSelection = delta < .5;
            final asset = widget.set.assets[index % widget.set.assets.length];
            final visibleNeighbor = delta <= widget.set.assets.length - .5;
            final opacity = isSelection
                ? (1 - widget.distance * .35) *
                      (1 - widget.distance * (1 - widget.entrance))
                : visibleNeighbor
                ? (1 - widget.distance) * widget.entrance * .65
                : 0.0;
            return IgnorePointer(
              ignoring: opacity < .01,
              child: Semantics(
                label: asset,
                button: true,
                selected: widget.active && isSelection,
                child: GestureDetector(
                  key: ValueKey('friend-icon-${widget.set.id}-$index'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (!widget.active) {
                      widget.onActivate();
                      return;
                    }
                    if (isSelection) {
                      widget.onClose();
                      return;
                    }
                    _scroll.animateTo(
                      index * _step,
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                    );
                  },
                  child: Opacity(
                    opacity: opacity,
                    child: Transform.translate(
                      offset: Offset(
                        0,
                        (page - index) * _step * (1 - widget.entrance),
                      ),
                      child: Transform.scale(
                        scale:
                            1 -
                            (math.min(1.0, delta) * .18 +
                                    widget.distance * .12) *
                                widget.entrance,
                        child: TickerMode(
                          enabled: opacity > .01,
                          child: Center(child: FriendIcon(asset: asset)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
    },
  );
}

class _IconSnapPhysics extends ScrollPhysics {
  const _IconSnapPhysics({super.parent});
  @override
  _IconSnapPhysics applyTo(ScrollPhysics? ancestor) =>
      _IconSnapPhysics(parent: buildParent(ancestor));
  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final tolerance = toleranceFor(position);
    var page = position.pixels / 96;
    if (velocity < -tolerance.velocity) page -= .5;
    if (velocity > tolerance.velocity) page += .5;
    final target = (page.round() * 96.0).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() < .01) return null;
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      target,
      velocity,
      tolerance: tolerance,
    );
  }
}
