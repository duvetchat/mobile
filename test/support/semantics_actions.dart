// A message's custom actions, as a screen reader offers them: its author's profile, the message it quotes, its
// reactions (mobile#54), which take no stops of their own.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// The custom actions' labels of every node on screen.
List<String> customActions(WidgetTester tester) {
  final labels = <String>[];
  for (final node in _nodes(tester)) {
    labels.addAll(actionLabels(node));
  }
  return labels;
}

/// [node]'s custom actions' labels: not the hints that word its tap or long press in a screen reader's own words.
List<String> actionLabels(SemanticsNode node) => [
  for (final id in node.getSemanticsData().customSemanticsActionIds ?? const <int>[])
    ?CustomSemanticsAction.getAction(id)!.label,
];

/// What [node]'s tap does, in a screen reader's own words ("double tap to show options"): its onTapHint.
String? tapHintOf(SemanticsNode node) => [
  for (final id in node.getSemanticsData().customSemanticsActionIds ?? const <int>[])
    if (CustomSemanticsAction.getAction(id) case final a? when a.action == SemanticsAction.tap) a.hint,
].firstOrNull;

/// Performs [action] on the last node on screen that offers it, as a screen reader's actions menu does.
Future<void> performAction(WidgetTester tester, String action) async {
  final id = CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: action));
  final node = _nodes(tester).lastWhere((n) => n.getSemanticsData().customSemanticsActionIds?.contains(id) ?? false);
  node.owner!.performAction(node.id, SemanticsAction.customAction, id);
  await tester.pumpAndSettle();
}

List<SemanticsNode> _nodes(WidgetTester tester) {
  final nodes = <SemanticsNode>[];
  void visit(SemanticsNode node) {
    if (!node.isMergedIntoParent) nodes.add(node);
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  for (final view in tester.binding.renderViews) {
    if (view.owner?.semanticsOwner?.rootSemanticsNode case final root?) visit(root);
  }
  return nodes;
}
