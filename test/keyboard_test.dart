// mobile#54: a keyboard, or a switch set to move as Tab does, reaches every control on the app's main screens, one
// after another, and gets out again: no control skipped, no control holding the focus.
import 'package:clock/clock.dart';
import 'package:duvet/deep_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/a11y_screens.dart';

class _NoLinks implements DeepLinkSource {
  @override
  Stream<Uri> get links => const Stream.empty();
}

/// The controls on screen: the nodes a tap acts on, as a screen reader or a switch meets them. Not a sheet's or a
/// dialog's barrier, which the keyboard's Escape closes instead.
Set<int> _controls(WidgetTester tester) {
  final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
  // A barrier: across the whole screen from its top, over what's behind a sheet or a menu.
  bool barrier(Rect r) => r.width >= screen.width - 1 && r.top <= 0.5 && r.height >= screen.height / 4;
  final found = <int>{};
  void visit(SemanticsNode node) {
    final data = node.getSemanticsData();
    if (!node.isMergedIntoParent &&
        !node.isInvisible &&
        !data.flagsCollection.isHidden &&
        data.hasAction(SemanticsAction.tap) &&
        _onScreen(tester, node) &&
        !barrier(_globalRect(tester, node))) {
      found.add(node.id);
    }
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  for (final view in tester.binding.renderViews) {
    final root = view.owner?.semanticsOwner?.rootSemanticsNode;
    if (root != null) visit(root);
  }
  return found;
}

/// [node]'s rect on screen, in logical pixels.
Rect _globalRect(WidgetTester tester, SemanticsNode node) {
  var rect = node.rect;
  for (SemanticsNode? n = node; n != null; n = n.parent) {
    if (n.transform case final t?) rect = MatrixUtils.transformRect(t, rect);
  }
  final ratio = tester.view.devicePixelRatio;
  return Rect.fromLTRB(rect.left / ratio, rect.top / ratio, rect.right / ratio, rect.bottom / ratio);
}

bool _onScreen(WidgetTester tester, SemanticsNode node) =>
    (Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio)).contains(
      _globalRect(tester, node).center,
    );

/// The control the focus is on: the nearest node a tap acts on, from the focused widget up.
int? _focused() {
  final context = FocusManager.instance.primaryFocus?.context;
  RenderObject? render = context?.findRenderObject();
  SemanticsNode? node;
  while (render != null && node == null) {
    node = render.debugSemantics;
    render = render.parent;
  }
  for (SemanticsNode? n = node; n != null; n = n.parent) {
    if (!n.isMergedIntoParent && n.getSemanticsData().hasAction(SemanticsAction.tap)) return n.id;
  }
  return null;
}

const _screens = [
  'chats',
  'dm',
  'rich chat',
  'spaces',
  'space rooms',
  'room',
  'calls',
  'you',
  'my account',
  'security',
  'appearance',
  'developer',
  'sign out',
  'message options',
  'emoji picker',
  'new conversation',
  'friends',
  'custom status',
  'storage',
  'storage picked',
  'space storage',
];

void main() {
  setUpAll(() => DeepLinkSource.instance = _NoLinks());

  for (final name in _screens) {
    testWidgets('Tab reaches every control of $name, and moves on from each', (tester) async {
      final semantics = tester.ensureSemantics();
      await withClock(day, () async {
        final r = await app(tester, (dark: true, scale: 1, spanish: false));
        await screens[name]!(tester, words(tester), r);
      });
      final controls = _controls(tester);
      expect(controls, isNotEmpty);
      final reached = <int?>[];
      // Twice round at most, and a few more for what scrolls into view.
      for (var i = 0; i < controls.length * 2 + 10; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        reached.add(_focused());
      }
      final missed = controls.difference(reached.toSet());
      expect(missed, isEmpty, reason: 'not reached: ${[for (final id in missed) _describe(tester, id)].join('; ')}');
      // Never held: the focus came back round to where it started, and moved on each time.
      expect(reached.skip(1).contains(reached.first), isTrue, reason: 'the focus never came back round');
      for (var i = 1; i < reached.length; i++) {
        expect(reached[i] != reached[i - 1] || reached[i] == null, isTrue, reason: 'held at ${reached[i]}');
      }
      semantics.dispose();
    });
  }
}

String _describe(WidgetTester tester, int id) {
  String? found;
  void visit(SemanticsNode node) {
    if (node.id == id) found = '${node.label} ${node.rect}';
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  for (final view in tester.binding.renderViews) {
    final root = view.owner?.semanticsOwner?.rootSemanticsNode;
    if (root != null) visit(root);
  }
  return found ?? '#$id';
}
