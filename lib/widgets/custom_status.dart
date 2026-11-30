import 'package:flutter/widgets.dart';

import '../data/images.dart';
import '../data/links.dart' show isDuvetId;
import '../data/models.dart';
import '../data/scope.dart';
import '../theme.dart';

/// [status] as spans beside a name (mobile#435): its emoji, as messages draw one, a custom one from its picture and
/// nothing once that fails, then its text in [style].
List<InlineSpan> statusSpans(BuildContext context, CustomStatus status, TextStyle style, {double size = 16}) {
  final emoji = status.emoji;
  return [
    if (emoji != null)
      isDuvetId(emoji)
          ? WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Image(
                image: cachedImage(
                  context.repository.emojiUrl(emoji),
                  cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
                ),
                width: size,
                height: size,
                fit: BoxFit.contain,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            )
          : TextSpan(text: emoji, style: DuvetType.emojiStyle(size)),
    if (emoji != null && status.text != null) TextSpan(text: ' ', style: style),
    if (status.text case final text?) TextSpan(text: text, style: style),
  ];
}

/// What screen readers say of [status]: a Unicode emoji and the text; a custom emoji's ID says nothing.
String statusLabel(CustomStatus status) =>
    [if (status.emoji case final emoji? when !isDuvetId(emoji)) emoji, ?status.text].join(' ');
