/// The rules that keep text a sender wrote out of refusals.
///
/// Two refusals can't carry sent text: is_refusal_vocabulary's `Refusal`,
/// whose words come only from enums, and checked_json's JsonFieldException
/// from 0.7.0, whose wording is a constant WantedPhrase. These rules close
/// the two ways around them: building some other FormatException, whose
/// message is any string, and catching an exception into a variable, whose
/// message can then be passed on.
library;

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/error/error.dart';
import 'package:enspyr_lint_rules/enspyr_lint_rules.dart';

/// The library that declares `Refusal`.
final _refusalLibrary = Uri.parse(
  'package:is_refusal_vocabulary/is_refusal_vocabulary.dart',
);

/// Whether [t] is is_refusal_vocabulary's `Refusal` or one of its cases,
/// known by its name and library, so a home-made `Refusal` is not one.
/// `Refusal` is sealed, so every case lives in its library.
bool _isRefusal(DartType? t) => switch (t) {
  InterfaceType(:final allSupertypes) => [t, ...allSupertypes].any(
    (s) =>
        s.element.name == 'Refusal' && s.element.library.uri == _refusalLibrary,
  ),
  _ => false,
};

/// Whether [t] is checked_json's JsonFieldException in a version whose
/// public constructors take no `String`, so its wording is a constant
/// WantedPhrase. Before 0.7.0, `JsonFieldException.at` took any string.
bool _isCheckedJsonFieldException(DartType? t) => switch (t) {
  InterfaceType(:final element)
      when element.name == 'JsonFieldException' &&
          element.library.uri.scheme == 'package' &&
          element.library.uri.pathSegments.first == 'checked_json' =>
    !element.constructors.any(
      (c) =>
          c.isPublic &&
          c.formalParameters.any((p) => p.type.isDartCoreString),
    ),
  _ => false,
};

/// Whether [t] is a refusal that can't carry sent text.
bool _isSafeRefusal(DartType? t) =>
    _isRefusal(t) || _isCheckedJsonFieldException(t);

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

/// Whether a rule about refusals applies where [c] is: outside tests.
bool _applies(RuleContext c) => !c.isInTestDirectory;

/// A `// refusal-ok:` comment followed by a reason.
final _refusalOk = RegExp(r'^//\s*refusal-ok:\s*\S');

// ------------------------------------------------------------ building

/// A FormatException built, or a constructor of one torn off, other than a
/// `Refusal` or a checked_json JsonFieldException from 0.7.0. A
/// JsonFieldException from an earlier checked_json is reported: it took any
/// string.
class NoFormatExceptionButRefusal extends AnalysisRule {
  static const code = LintCode(
    'no_format_exception_but_refusal',
    'A {0} built where only a refusal holding no sent text may be: its '
        'message can hold sent text.',
    correctionMessage:
        "Throw is_refusal_vocabulary's Refusal (Refusal.of(part), "
        'Refusal.because(sentence), Refusal.within(cause, sentence)) or let '
        "checked_json's readers refuse. Otherwise write "
        '`// refusal-ok: <why>` on the line or in the comment just above it.',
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
    r.addDotShorthandConstructorInvocation(this, visitor);
    r.addDotShorthandPropertyAccess(this, visitor);
  }
}

class _NoFormatException extends SimpleAstVisitor<void> {
  _NoFormatException(this.rule);
  final AnalysisRule rule;
  final _reasons = ReasonComments(_refusalOk);

  void _check(AstNode node, DartType? built) {
    if (!_isFormatException(built) || _isSafeRefusal(built)) return;
    if (_reasons.covers(node, node.offset)) return;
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

  // `.named(x)`, when `named` is a constructor.
  @override
  void visitDotShorthandConstructorInvocation(
    DotShorthandConstructorInvocation node,
  ) => _check(node, node.staticType);

  // `.named` torn off, as in `.named.call(x)`, or a static getter.
  @override
  void visitDotShorthandPropertyAccess(DotShorthandPropertyAccess node) {
    if (node.propertyName.element case ConstructorElement(:final returnType)) {
      _check(node, returnType);
    }
  }
}

// ------------------------------------------------------------ catching

/// A catch that binds the exception to a variable (not `_`) when what it
/// catches could be a FormatException other than a `Refusal` or a checked_json
/// JsonFieldException from 0.7.0. An unbound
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
        'Refusal or a JsonFieldException. If the message must be read, write '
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
    if (!_couldBeFormatException(caught) || _isSafeRefusal(caught)) return;
    if (_reasons.covers(node, bound.offset)) return;
    rule.reportAtNode(
      bound,
      arguments: [caught?.getDisplayString() ?? 'anything'],
    );
  }
}
