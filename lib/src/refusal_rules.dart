/// The rules that keep text a sender wrote out of refusals, in a package
/// that depends on is_refusal_vocabulary.
///
/// A refusal's words come only from enums there, so a `Refusal` can't carry
/// sent text. These rules close the two ways around it: building some other
/// FormatException, whose message is any string, and catching an exception
/// into a variable, whose message can then be passed on.
library;

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/file_system/file_system.dart';
import 'package:enspyr_lint_rules/enspyr_lint_rules.dart';
import 'package:yaml/yaml.dart';

/// The library that declares `Refusal`.
final _refusalLibrary = Uri.parse(
  'package:is_refusal_vocabulary/is_refusal_vocabulary.dart',
);

/// Whether [t] is is_refusal_vocabulary's `Refusal`, known by its name and
/// its library, so a home-made `Refusal` is not one.
bool _isRefusal(DartType? t) => switch (t) {
  InterfaceType(:final element) =>
    element.name == 'Refusal' && element.library.uri == _refusalLibrary,
  _ => false,
};

/// Whether a value of type [t] could be a FormatException: [t] is one, or
/// is one of its supertypes (`Object`, `Exception`, or none written).
bool _couldBeFormatException(DartType? t) => switch (t) {
  null || DynamicType() => true,
  InterfaceType(:final element)
      when element.library.isDartCore &&
          (element.name == 'Object' || element.name == 'Exception') =>
    true,
  _ => _isFormatException(t),
};

/// Whether [t] is dart:core's FormatException or a subtype of it.
bool _isFormatException(DartType? t) => switch (t) {
  InterfaceType(:final allSupertypes) => [t, ...allSupertypes].any(
    (s) => s.element.name == 'FormatException' && s.element.library.isDartCore,
  ),
  _ => false,
};

/// Whether the package at [root] depends on is_refusal_vocabulary, worked
/// out once for each text its pubspec has.
bool _usesRefusals(Folder? root) {
  final pubspec = root?.getFile('pubspec.yaml');
  if (pubspec == null || !pubspec.exists) return false;
  final text = pubspec.readAsStringSync();
  return _usesRefusalsByPubspec[text] ??= switch (_loadYaml(text)) {
    // wire-ok: pubspec.yaml's own keys.
    {'dependencies': final Map<Object?, Object?> dependencies} =>
      dependencies.containsKey('is_refusal_vocabulary'),
    _ => false,
  };
}

final _usesRefusalsByPubspec = <String, bool>{};

Object? _loadYaml(String text) {
  try {
    return loadYaml(text);
  } on YamlException {
    return null;
  }
}

/// Whether a rule about refusals applies where [c] is: outside tests, in a
/// package that depends on is_refusal_vocabulary or a library that imports
/// `Refusal` through another package's export.
bool _applies(RuleContext c) =>
    !c.isInTestDirectory &&
    (_usesRefusals(c.package?.root) || _importsRefusal(c.libraryElement));

/// Whether [library] imports a library that exports `Refusal`.
bool _importsRefusal(LibraryElement? library) => [
  for (final f in library?.fragments ?? <LibraryFragment>[])
    ...f.importedLibraries,
].any(
  (imported) => switch (imported.exportNamespace.get2('Refusal')) {
    final InterfaceElement e => _isRefusal(e.thisType),
    _ => false,
  },
);

// ------------------------------------------------------------ building

/// A FormatException built, or a constructor of one torn off, other than a
/// `Refusal`. checked_json's JsonFieldException is one.
class NoFormatExceptionButRefusal extends AnalysisRule {
  static const code = LintCode(
    'no_format_exception_but_refusal',
    'A {0} built where only a Refusal may be: its message can hold sent text.',
    correctionMessage:
        'Throw a Refusal: Refusal.of(part), Refusal.because(sentence) or '
        'Refusal.within(cause, sentence).',
  );

  NoFormatExceptionButRefusal()
    : super(
        name: 'no_format_exception_but_refusal',
        description: 'No FormatException built but a Refusal.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(RuleVisitorRegistry r, RuleContext c) {
    if (!_applies(c)) return;
    final visitor = _NoFormatException(this);
    r.addInstanceCreationExpression(this, visitor);
    r.addConstructorReference(this, visitor);
  }
}

class _NoFormatException extends SimpleAstVisitor<void> {
  _NoFormatException(this.rule);
  final AnalysisRule rule;

  void _check(AstNode node, DartType? built) {
    if (!_isFormatException(built) || _isRefusal(built)) return;
    rule.reportAtNode(node, arguments: [built!.getDisplayString()]);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) =>
      _check(node, node.staticType);

  @override
  void visitConstructorReference(ConstructorReference node) => _check(
    node,
    switch (node.staticType) {
      FunctionType(:final returnType) => returnType,
      _ => null,
    },
  );
}

// ------------------------------------------------------------ catching

/// A catch that binds the exception to a variable (not `_`) when what it
/// catches could be a FormatException other than a `Refusal`. An unbound
/// `on FormatException { … }` passes nothing on, and an exception that can't
/// be a FormatException holds no refusal.
///
/// A sender's text gets into some other exception only through code built to
/// put it there, which a rule can't tell from code that doesn't; a
/// FormatException holds whatever its builder was given.
class NoBoundCatchButRefusal extends AnalysisRule {
  static const code = LintCode(
    'no_bound_catch_but_refusal',
    'A catch binds a {0}, whose message can hold sent text.',
    correctionMessage:
        'Catch without binding (`on FormatException { … }`), or catch a '
        'Refusal. If the message must be read, write '
        '`// refusal-ok: <why>` on the line or in the comment just above it.',
  );

  NoBoundCatchButRefusal()
    : super(
        name: 'no_bound_catch_but_refusal',
        description: 'No catch binding an exception but a Refusal.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(RuleVisitorRegistry r, RuleContext c) {
    if (!_applies(c)) return;
    r.addCatchClause(this, _NoBoundCatch(this));
  }
}

/// A `// refusal-ok:` comment followed by a reason.
final _refusalOk = RegExp(r'^//\s*refusal-ok:\s*\S');

class _NoBoundCatch extends SimpleAstVisitor<void> {
  _NoBoundCatch(this.rule);
  final AnalysisRule rule;
  final _reasons = ReasonComments(_refusalOk);

  @override
  void visitCatchClause(CatchClause node) {
    final bound = node.exceptionParameter;
    // `catch (_)` binds nothing.
    if (bound == null || bound.name.lexeme == '_') return;
    final caught = node.exceptionType?.type;
    if (!_couldBeFormatException(caught) || _isRefusal(caught)) return;
    if (_reasons.covers(node, bound.offset)) return;
    rule.reportAtNode(
      bound,
      arguments: [caught?.getDisplayString() ?? 'anything'],
    );
  }
}
