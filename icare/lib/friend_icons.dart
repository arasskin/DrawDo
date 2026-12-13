import 'package:flutter/material.dart';

const squareIconNames = ['red', 'yellow', 'blue', 'orange', 'green', 'violet'];
const _bases = [
  0xFFE53835,
  0xFFF3CD22,
  0xFF2861D5,
  0xFFEC7929,
  0xFF37A65B,
  0xFF8053CB,
];

class FriendIconSet {
  const FriendIconSet(this.id, this.label, this.assets);
  final String id, label;
  final List<String> assets;
}

List<FriendIconSet> friendIconSets(List<String> assets, String? selected) {
  final images = assets.where((a) => !a.startsWith('square:')).toSet();
  if (selected != null && !selected.startsWith('square:')) images.add(selected);
  const animals = {'penguin.webp', 'fish.webp'};
  return [
    FriendIconSet('squares', 'Squares', [
      for (final name in squareIconNames) 'square:$name',
    ]),
    if (images.any((a) => !animals.contains(a)))
      FriendIconSet(
        'objects',
        'Objects',
        images.where((a) => !animals.contains(a)).toList(),
      ),
    if (images.any(animals.contains))
      FriendIconSet(
        'animals',
        'Animals',
        images.where(animals.contains).toList(),
      ),
  ];
}

class FriendIcon extends StatelessWidget {
  const FriendIcon({super.key, required this.asset, this.size = 80});
  final String asset;
  final double size;
  @override
  Widget build(BuildContext context) {
    final index = asset.startsWith('square:')
        ? squareIconNames.indexOf(asset.substring(7))
        : -1;
    if (index >= 0) {
      return SizedBox.square(
        dimension: size,
        child: Center(
          child: SizedBox.square(
            dimension: size * .675,
            child: ColoredBox(
              key: ValueKey('friend-square-${squareIconNames[index]}'),
              color: Color(_bases[index]).withValues(alpha: .9),
            ),
          ),
        ),
      );
    }
    return Image.asset(
      'assets/animated/$asset',
      width: size,
      height: size,
      fit: BoxFit.contain,
    );
  }
}
