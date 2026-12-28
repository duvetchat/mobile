import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:re_highlight/languages/bash.dart';
import 'package:re_highlight/languages/c.dart';
import 'package:re_highlight/languages/cpp.dart';
import 'package:re_highlight/languages/csharp.dart';
import 'package:re_highlight/languages/css.dart';
import 'package:re_highlight/languages/dart.dart';
import 'package:re_highlight/languages/dockerfile.dart';
import 'package:re_highlight/languages/go.dart';
import 'package:re_highlight/languages/graphql.dart';
import 'package:re_highlight/languages/ini.dart';
import 'package:re_highlight/languages/java.dart';
import 'package:re_highlight/languages/javascript.dart';
import 'package:re_highlight/languages/json.dart';
import 'package:re_highlight/languages/kotlin.dart';
import 'package:re_highlight/languages/lua.dart';
import 'package:re_highlight/languages/markdown.dart';
import 'package:re_highlight/languages/php.dart';
import 'package:re_highlight/languages/python.dart';
import 'package:re_highlight/languages/ruby.dart';
import 'package:re_highlight/languages/rust.dart';
import 'package:re_highlight/languages/sql.dart';
import 'package:re_highlight/languages/swift.dart';
import 'package:re_highlight/languages/typescript.dart';
import 'package:re_highlight/languages/xml.dart';
import 'package:re_highlight/languages/yaml.dart';
import 'package:re_highlight/re_highlight.dart';
import 'package:re_highlight/styles/github-dark.dart';
import 'package:re_highlight/styles/github.dart';

import '../data/code_theme.dart';

/// The desktop's languages (its `markdown.ts` LANGS), and Dart. Their
/// aliases come with them: `js`, `jsx`, `ts`, `tsx`, `sh`, `html`, `toml`…
/// Svelte and Zig, which highlight.js has no rules for, stay plain.
final _highlight = Highlight()
  ..registerLanguages({
    'bash': langBash,
    'c': langC,
    'cpp': langCpp,
    'csharp': langCsharp,
    'css': langCss,
    'dart': langDart,
    'dockerfile': langDockerfile,
    'go': langGo,
    'graphql': langGraphql,
    'ini': langIni,
    'java': langJava,
    'javascript': langJavascript,
    'json': langJson,
    'kotlin': langKotlin,
    'lua': langLua,
    'markdown': langMarkdown,
    'php': langPhp,
    'python': langPython,
    'ruby': langRuby,
    'rust': langRust,
    'sql': langSql,
    'swift': langSwift,
    'typescript': langTypescript,
    'xml': langXml,
    'yaml': langYaml,
  });

// GitHub's colors, as the desktop's theme has them, without their own
// background: the code block keeps the app's.
final _dark = {...githubDarkTheme}..remove('root');
final _light = {...githubTheme}..remove('root');

Map<String, TextStyle> _styles(bool dark, CodeTheme? custom) =>
    custom != null && custom.dark == dark ? custom.styles : (dark ? _dark : _light);

/// A block of code and its language, by any of its names.
typedef CodeBlock = (String code, String language);

/// A stretch of a block's text, and what a theme colors it by.
typedef CodeRun = (String text, String? scope);

/// [code] in [language]'s colors, over [base]; null for a language it
/// doesn't know, which then shows plain. A [custom] theme is used on a
/// surface of its own darkness; GitHub's elsewhere. It's worked out in place:
/// for the app's own code, a message's being [CodeText]'s.
TextSpan? highlightCode(
  String code,
  String language, {
  required TextStyle base,
  required bool dark,
  CodeTheme? custom,
}) => switch (_highlightRuns((code, language))) {
  final runs? => _spanOf(runs, base, _styles(dark, custom)),
  null => null,
};

TextSpan _spanOf(List<CodeRun> runs, TextStyle base, Map<String, TextStyle> styles) => TextSpan(
  style: base,
  children: [for (final (text, scope) in runs) TextSpan(text: text, style: styles[scope])],
);

bool _knows(String language) => _highlight.getLanguage(language.toLowerCase()) != null;

List<CodeRun>? _highlightRuns(CodeBlock block) {
  final (code, language) = block;
  if (!_knows(language)) return null;
  final renderer = _Runs();
  _highlight.highlight(code: code, language: language.toLowerCase()).render(renderer);
  // It hands over only what it had read of a block its rules fail on, which then shows plain, and whole.
  return renderer.runs.map((run) => run.$1).join() == code ? renderer.runs : null;
}

class _Runs implements HighlightRenderer {
  final runs = <CodeRun>[];
  final _scopes = <String?>[];

  @override
  void addText(String text) => runs.add((text, _scopes.lastOrNull));

  @override
  void openNode(DataNode node) => _scopes.add(node.scope);

  @override
  void closeNode(DataNode node) => _scopes.removeLast();
}

/// The colors of messages' code blocks, worked out off the UI isolate, one
/// block at a time, and kept: a row built again asks for nothing.
class CodeColors {
  /// The app's.
  static CodeColors instance = CodeColors();

  CodeColors({
    this.work = _highlightRuns,
    this.limit = const Duration(seconds: 1),
    this.isolates = !kIsWeb,
    this.keptMost = 200000,
  });

  /// A block's runs, or null for one that shows plain. A top-level or a static function: an isolate runs it.
  final List<CodeRun>? Function(CodeBlock block) work;

  /// How long a block may take, several times what a message's longest does on a slow phone: past it the block's
  /// isolate is killed, and the block stays plain.
  final Duration limit;

  /// Whether each block gets an isolate. Without them its colors are worked out in place, for blocks of [inPlaceMost]
  /// characters at most, which take a few milliseconds: longer ones stay plain.
  final bool isolates;
  static const inPlaceMost = 500;

  /// The characters of all the blocks whose colors are kept, about forty of the longest messages': past them, the ones
  /// shown longest ago go.
  final int keptMost;

  // The one shown last at the end, and those that show plain with no runs.
  final _kept = <CodeBlock, List<CodeRun>?>{};
  var _keptCharacters = 0;

  // The one asked for last at the end, which goes first: it's likelier to be on screen still.
  final _asked = <CodeBlock, Completer<List<CodeRun>?>>{};
  var _working = false;

  /// [block]'s runs, null in it for one that shows plain; null while they aren't known, to [ask] for.
  ({List<CodeRun>? runs})? known(CodeBlock block) {
    if (block.$1.isEmpty || !_knows(block.$2)) return (runs: null);
    if (!isolates && block.$1.length > inPlaceMost) return (runs: null);
    if (_kept.containsKey(block)) {
      final runs = _kept.remove(block);
      return (runs: _kept[block] = runs);
    }
    return isolates ? null : (runs: _keep(block, work(block)));
  }

  /// The runs of a block that isn't [known].
  Future<List<CodeRun>?> ask(CodeBlock block) {
    final asked = _asked[block] = _asked.remove(block) ?? Completer();
    if (!_working) unawaited(_workThrough());
    return asked.future;
  }

  Future<void> _workThrough() async {
    _working = true;
    while (_asked.isNotEmpty) {
      final block = _asked.keys.last;
      final runs = _keep(block, await _offThread(block));
      _asked.remove(block)!.complete(runs);
    }
    _working = false;
  }

  List<CodeRun>? _keep(CodeBlock block, List<CodeRun>? runs) {
    _kept[block] = runs;
    _keptCharacters += block.$1.length;
    while (_keptCharacters > keptMost) {
      final oldest = _kept.keys.first;
      _kept.remove(oldest);
      _keptCharacters -= oldest.$1.length;
    }
    return runs;
  }

  Future<List<CodeRun>?> _offThread(CodeBlock block) async {
    final answer = ReceivePort();
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(_work, (answer.sendPort, work, block), onError: answer.sendPort);
      return await answer.first.timeout(limit) as List<CodeRun>?;
    } catch (_) {
      // Out of time, or failed, whose answer is an error's: plain.
      return null;
    } finally {
      isolate?.kill(priority: Isolate.immediate);
      answer.close();
    }
  }

  static void _work((SendPort, List<CodeRun>? Function(CodeBlock), CodeBlock) asked) {
    final (answer, work, block) = asked;
    Isolate.exit(answer, work(block));
  }
}

/// A message's code in its [language]'s colors, plain until they're known,
/// and for good when it has none.
class CodeText extends StatefulWidget {
  final String code;
  final String? language;
  final TextStyle style;

  /// Whether the surface under it is dark, and the [custom] theme for those of its own darkness.
  final bool dark;
  final CodeTheme? custom;

  const CodeText(this.code, {super.key, this.language, required this.style, required this.dark, this.custom});

  @override
  State<CodeText> createState() => _CodeTextState();
}

class _CodeTextState extends State<CodeText> {
  List<CodeRun>? _runs;

  // Made once for its runs, its style and its theme, not each build.
  TextSpan? _span;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(CodeText old) {
    super.didUpdateWidget(old);
    if (old.code != widget.code || old.language != widget.language) _read();
    if (old.style != widget.style || old.dark != widget.dark || old.custom != widget.custom) _span = null;
  }

  void _read() {
    _runs = _span = null;
    final language = widget.language;
    if (language == null) return;
    final block = (widget.code, language);
    if (CodeColors.instance.known(block) case final known?) {
      _runs = known.runs;
      return;
    }
    CodeColors.instance.ask(block).then((runs) {
      if (!mounted || runs == null || block != (widget.code, widget.language)) return;
      setState(() {
        _runs = runs;
        _span = null;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final language = widget.language;
    if (language == null || !_knows(language)) return Text(widget.code, style: widget.style);
    // The colors go under the style the plain text has, so they never move a line.
    return Text.rich(
      _span ??= switch (_runs) {
        final runs? => _spanOf(runs, widget.style, _styles(widget.dark, widget.custom)),
        null => TextSpan(text: widget.code, style: widget.style),
      },
    );
  }
}
