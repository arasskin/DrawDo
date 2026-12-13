import 'package:cljd_icare/friend_icons.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sets preserve old assets and omit empty categories', () {
    final sets = friendIconSets([
      'heart.gif',
      'penguin.webp',
      'fish.webp',
    ], 'star.gif');
    expect(sets.map((s) => s.id), ['squares', 'objects', 'animals']);
    expect(sets[1].assets, ['heart.gif', 'star.gif']);
    expect(sets[2].assets, ['penguin.webp', 'fish.webp']);
    expect(friendIconSets([], 'square:blue').map((s) => s.id), ['squares']);
  });
}
