/// The rules for stricter Dart that a plugin can check, or the part of one it
/// can see.
///
/// None of them report in a package's test directories (`test/`,
/// `integration_test/`, `test_driver/`): a test builds bad input on purpose,
/// and casting a fixture is how it says what it expects.
library;

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/dart/element/type_system.dart';
import 'package:analyzer/error/error.dart';

/// Every rule the plugin registers.
final List<AnalysisRule> rules = [
  NoDynamic(),
  NoCastFromUntyped(),
  NoDefaultOnClosedType(),
  NoIgnoreComment(),
  NoJsonObjectCheck(),
  NoStringLiteralCompare(),
  NoVisibleForTesting(),
];

// ---------------------------------------------------------------- dynamic

/// Any `dynamic` written out. JSON arrives as `Object?`.
class NoDynamic extends AnalysisRule {
  static const code = LintCode(
    'no_dynamic',
    "Don't write `dynamic`.",
    correctionMessage: 'JSON arrives as Object?; narrow it with a pattern.',
  );

  NoDynamic() : super(name: 'no_dynamic', description: 'No written dynamic.');

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(RuleVisitorRegistry r, RuleContext c) {
    if (c.isInTestDirectory) return;
    r.addNamedType(this, _NoDynamic(this));
  }
}

class _NoDynamic extends SimpleAstVisitor<void> {
  _NoDynamic(this.rule);
  final AnalysisRule rule;

  @override
  void visitNamedType(NamedType node) {
    if (node.name.lexeme == 'dynamic') rule.reportAtNode(node);
  }
}

// ---------------------------------------------------------------- casts

/// `as` on a value whose type says nothing: `dynamic`, `Object` or `Object?`,
/// a type parameter bounded by one, or a generic whose arguments are one
/// (`List<Object?>`). That is what JSON, a map lookup, an isolate message and
/// `ProcessResult.stdout` arrive as.
///
/// A cast with a reason is allowed: `// cast-ok: <why>` on its line or the
/// line above.
class NoCastFromUntyped extends AnalysisRule {
  static const code = LintCode(
    'no_cast_from_untyped',
    'Narrowing an untyped value with `as` or `.cast`.',
    correctionMessage:
        'Use a pattern (`case final String s`) or a JsonObject reader, which '
        'names the field when it is wrong. If a cast is really right here, write '
        '`// cast-ok: <why>` on or above the line.',
  );

  NoCastFromUntyped()
    : super(
        name: 'no_cast_from_untyped',
        description: 'No as on dynamic, Object? or a generic of them.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(RuleVisitorRegistry r, RuleContext c) {
    if (c.isInTestDirectory) return;
    final v = _NoCast(this, c);
    r.addAsExpression(this, v);
    r.addMethodInvocation(this, v);
  }
}

/// Whether [t] carries no type information a reader can rely on.
///
/// [seen] holds the type parameters already being looked through, so a bound
/// that leads back to its own parameter (`T extends Comparable<T>`) ends
/// instead of recursing: a parameter met again adds nothing new.
bool _untyped(DartType t, [Set<TypeParameterElement> seen = const {}]) =>
    switch (t) {
      DynamicType() => true,
      TypeParameterType(:final element, :final bound) =>
        !seen.contains(element) && _untyped(bound, {...seen, element}),
      InterfaceType(:final typeArguments) =>
        t.isDartCoreObject || typeArguments.any((a) => _untyped(a, seen)),
      _ => false,
    };

/// A `// cast-ok:` comment followed by a reason.
final _castOk = RegExp(r'^//\s*cast-ok:\s*\S');

class _NoCast extends SimpleAstVisitor<void> {
  _NoCast(this.rule, this.context);
  final AnalysisRule rule;
  final RuleContext context;
  final _reasons = _Reasons(_castOk);

  @override
  void visitAsExpression(AsExpression node) {
    final from = node.expression.staticType;
    if (from == null || !_untyped(from)) return;
    if (_reasons.cover(node, node.asOperator.offset)) return;
    rule.reportAtNode(node);
  }

  /// `.cast<R>()` on a value whose type arguments say nothing
  /// (`List<Object?>`, `Map<dynamic, dynamic>`): the same unchecked
  /// narrowing as `as`, one element at a time. The `<R>` may be written or
  /// inferred.
  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name != 'cast') return;
    final from = node.realTarget?.staticType;
    final untyped = switch (from) {
      DynamicType() => true,
      InterfaceType(:final typeArguments) => typeArguments.any(_untyped),
      _ => false,
    };
    if (!untyped) return;
    if (_reasons.cover(node, node.methodName.offset)) return;
    rule.reportAtNode(node);
  }
}

/// The comments matching [marker] (a `cast-ok:` or `wire-ok:` with a reason),
/// and the lines each one covers.
class _Reasons {
  _Reasons(this.marker);
  final RegExp marker;

  /// The lines (0-based) of the unit [_linesOf] that a marker covers, found
  /// once per unit.
  CompilationUnit? _linesOf;
  Set<int> _okLines = const {};

  /// Whether a marker covers the line holding [offset] in [node]'s unit: one
  /// at the end of that line, or one on a line of its own just above it. A
  /// marker after code covers only its own line, so it says nothing about the
  /// code below it. Comments are read as tokens, so the words in a string
  /// literal are not one.
  bool cover(AstNode node, int offset) {
    final unit = node.root;
    if (unit is! CompilationUnit) return false;
    int lineOf(int offset) => unit.lineInfo.getLocation(offset).lineNumber - 1;
    if (!identical(unit, _linesOf)) {
      _linesOf = unit;
      _okLines = {
        for (final (:comment, :before) in _comments(unit))
          if (marker.hasMatch(comment.lexeme)) ...[
            lineOf(comment.offset),
            if (before == null || lineOf(before.end) < lineOf(comment.offset))
              lineOf(comment.offset) + 1,
          ],
      };
    }
    return _okLines.contains(lineOf(offset));
  }
}

/// Every comment in [unit], with the code token [before] it (null at the
/// start of the file). Comments hang off the token after them; the ones at
/// the end of the file hang off EOF, which the walk reaches last.
Iterable<({Token comment, Token? before})> _comments(
  CompilationUnit unit,
) sync* {
  Token? t = unit.beginToken;
  while (true) {
    final previous = t?.previous;
    final before = previous == null || previous.isEof ? null : previous;
    for (Token? c = t?.precedingComments; c != null; c = c.next) {
      yield (comment: c, before: before);
    }
    if (t == null || t.isEof) return;
    t = t.next;
  }
}

// ---------------------------------------------------------------- catch-alls

/// `default` or `_` in a switch on an enum or a sealed class. Naming every
/// case makes the next one added fail to compile until the switch handles it.
class NoDefaultOnClosedType extends AnalysisRule {
  static const code = LintCode(
    'no_default_on_closed_type',
    'A catch-all on {0} hides the next case added to it.',
    correctionMessage: 'Name every case, so a new one fails to compile here.',
  );

  NoDefaultOnClosedType()
    : super(
        name: 'no_default_on_closed_type',
        description: 'No default or _ on an enum or sealed type.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(RuleVisitorRegistry r, RuleContext c) {
    if (c.isInTestDirectory) return;
    final v = _NoDefault(this, c.typeSystem);
    r.addSwitchStatement(this, v);
    r.addSwitchExpression(this, v);
  }
}

class _NoDefault extends SimpleAstVisitor<void> {
  _NoDefault(this.rule, this.types);
  final AnalysisRule rule;
  final TypeSystem types;

  /// The enum or sealed class [t] is, by name; null when it is open. A type
  /// parameter is what its bound is: `T extends E` is closed when `E` is.
  String? _closed(DartType? t) => switch (t) {
    TypeParameterType(:final bound) => _closed(bound),
    _ => switch (t?.element) {
      final EnumElement e => 'enum ${e.name}',
      final ClassElement c when c.isSealed => 'sealed ${c.name}',
      _ => null,
    },
  };

  /// An unguarded case that every value of the closed type matches, however
  /// it is spelled: `_`, `final other`, `var x`, `E _`, `S()` or `S(:final x)`
  /// on an `S`, or an `||` or `&&` built of them. A `null` arm beside it does
  /// not change that: the case still takes every value of the type itself.
  bool _isCatchAll(GuardedPattern g, DartType of) =>
      g.whenClause == null &&
      _matchesAll(g.pattern, types.promoteToNonNull(of));

  bool _matchesAll(DartPattern p, DartType of) => switch (p) {
    WildcardPattern(:final type) => _covers(type, of),
    DeclaredVariablePattern(:final type) => _covers(type, of),
    ObjectPattern(:final type, :final fields) =>
      _covers(type, of) && fields.every((f) => _takesAnything(f.pattern)),
    ParenthesizedPattern(:final pattern) => _matchesAll(pattern, of),
    LogicalOrPattern(:final leftOperand, :final rightOperand) =>
      _matchesAll(leftOperand, of) || _matchesAll(rightOperand, of),
    LogicalAndPattern(:final leftOperand, :final rightOperand) =>
      _matchesAll(leftOperand, of) && _matchesAll(rightOperand, of),
    // Each of these tests the value, or (`as`, `!`) throws for some of it. An
    // `as` to a type every value already is (`final x as S` on an S) would
    // match all, but the analyzer reports it as unnecessary_cast_pattern,
    // which --fatal-infos fails, so it is not counted twice here.
    AssignedVariablePattern() ||
    CastPattern() ||
    ConstantPattern() ||
    ListPattern() ||
    MapPattern() ||
    NullAssertPattern() ||
    NullCheckPattern() ||
    RecordPattern() ||
    RelationalPattern() => false,
  };

  /// A field's pattern that checks nothing about the field: `_`, or a
  /// variable with no type written.
  bool _takesAnything(DartPattern p) =>
      (p is WildcardPattern && p.type == null) ||
      (p is DeclaredVariablePattern && p.type == null) ||
      (p is ParenthesizedPattern && _takesAnything(p.pattern));

  /// Whether a pattern typed [annotation] (none: any) takes every [of].
  bool _covers(TypeAnnotation? annotation, DartType of) =>
      switch (annotation?.type) {
        null => annotation == null,
        final t => types.isSubtypeOf(of, t),
      };

  @override
  void visitSwitchStatement(SwitchStatement node) {
    final of = node.expression.staticType;
    final closed = _closed(of);
    if (of == null || closed == null) return;
    for (final m in node.members) {
      if (m is SwitchDefault ||
          (m is SwitchPatternCase && _isCatchAll(m.guardedPattern, of))) {
        rule.reportAtNode(m, arguments: [closed]);
      }
    }
  }

  @override
  void visitSwitchExpression(SwitchExpression node) {
    final of = node.expression.staticType;
    final closed = _closed(of);
    if (of == null || closed == null) return;
    for (final c in node.cases) {
      if (_isCatchAll(c.guardedPattern, of)) {
        rule.reportAtNode(c, arguments: [closed]);
      }
    }
  }
}

// ---------------------------------------------------------------- ignores

/// Any `// ignore:` or `// ignore_for_file:`, including the
/// `// ignore: is_lint_rules/<rule>` that would silence these rules.
class NoIgnoreComment extends AnalysisRule {
  static const code = LintCode(
    'no_ignore_comment',
    'An `// ignore:` silences the analyzer.',
    correctionMessage: 'Fix the type instead.',
  );

  NoIgnoreComment()
    : super(name: 'no_ignore_comment', description: 'No ignore comments.');

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(RuleVisitorRegistry r, RuleContext c) {
    if (c.isInTestDirectory) return;
    r.addCompilationUnit(this, _NoIgnore(this));
  }
}

/// The analyzer obeys `//+ *ignore:` at the start of a comment, so a doc
/// comment (`/// ignore:`) is one too.
final _ignore = RegExp(r'^//+\s*ignore(_for_file)?\s*:');

class _NoIgnore extends SimpleAstVisitor<void> {
  _NoIgnore(this.rule);
  final AnalysisRule rule;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    for (final (:comment, before: _) in _comments(node)) {
      if (_ignore.hasMatch(comment.lexeme)) rule.reportAtToken(comment);
    }
  }
}

// ---------------------------------------------------------------- JSON objects

/// A type test that checks for a JSON object outside the library that
/// declares `JsonObject`: `as`, `is`, a pattern typed with the type, or
/// `whereType`/`cast` with it as the type argument, including inside another
/// type (`List<JsonObject>`). The types are `JsonObject` and its
/// representation, a `Map` with `String` keys and `Object?` or `dynamic`
/// values, however it is spelled (a typedef of it is the same type).
///
/// A JsonObject comes only through its doors, which check. When JsonObject
/// is an extension type, a test against it tests the map inside: the check
/// the doors make, made again somewhere else. When it is a class, a test
/// against it on a decoded value never passes, since `jsonDecode` builds
/// plain maps: `x is JsonObject` is false and `x as JsonObject` throws.
/// Either way a test against the bare map is the doors' check made again,
/// and a JsonObject passes it too. A test that can fail only on null (`case
/// final JsonObject j` on a `JsonObject?`) says nothing about the map and is
/// not reported.
///
/// JsonObject is known by name, an extension type or a class called
/// `JsonObject`, so the rule holds wherever it is declared, in the package or
/// one it uses. The bare map is reported only in a library that can see a
/// JsonObject: one whose package, through its own imports, imports a library
/// exporting one. Elsewhere (a package that does not depend on it) a
/// string-keyed map is all there is. That scope is found from the imports
/// themselves, not from a list of package names, so it follows the type
/// wherever it moves.
class NoJsonObjectCheck extends AnalysisRule {
  static const code = LintCode(
    'no_json_object_check',
    'A type test against {0}, where a JsonObject door belongs.',
    correctionMessage:
        'Get a JsonObject through a door: JsonObject.decode(text) for wire '
        'text, JsonObject.parse(value) for a decoded value (null when it is '
        'not an object), or .object(key) or .objects(key) for one inside '
        'another.',
  );

  NoJsonObjectCheck()
    : super(
        name: 'no_json_object_check',
        description: 'No as, is or pattern on JsonObject or its map.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(RuleVisitorRegistry r, RuleContext c) {
    if (c.isInTestDirectory) return;
    final library = c.libraryElement;
    // The library that declares JsonObject is the one whose doors check.
    if (library == null ||
        library.extensionTypes.any(_isJsonObjectElement) ||
        library.classes.any(_isJsonObjectElement)) {
      return;
    }
    r.addNamedType(
      this,
      _NoJsonObjectCheck(
        this,
        c.typeSystem,
        maps: _seesJsonObject(library, c.package?.root.path),
      ),
    );
  }
}

/// Whether [t] is a JsonObject.
bool _isJsonObject(DartType? t) => _isJsonObjectElement(t?.element);

/// Whether [t] is what a JsonObject holds: a map with `String` keys and
/// `Object?` or `dynamic` values.
bool _isJsonMap(DartType? t) => switch (t) {
  InterfaceType(isDartCoreMap: true, typeArguments: [final k, final v]) =>
    k.isDartCoreString &&
        (v is DynamicType ||
            (v.isDartCoreObject &&
                v.nullabilitySuffix == NullabilitySuffix.question)),
  _ => false,
};

/// Whether [library] can name a JsonObject: it, or a library of its own
/// package (under [root]) that it imports directly or through others,
/// imports a library whose exports include one.
bool _seesJsonObject(LibraryElement library, String? root) {
  bool own(LibraryElement l) =>
      root != null && l.firstFragment.source.fullName.startsWith(root);
  final seen = <LibraryElement>{};
  final todo = [library];
  while (todo.isNotEmpty) {
    final l = todo.removeLast();
    if (!seen.add(l)) continue;
    for (final f in l.fragments) {
      for (final imported in f.importedLibraries) {
        if (_isJsonObjectElement(imported.exportNamespace.get2('JsonObject'))) {
          return true;
        }
        if (own(imported)) todo.add(imported);
      }
    }
  }
  return false;
}

/// Whether [e] declares a JsonObject: an extension type or a class of that
/// name.
bool _isJsonObjectElement(Element? e) =>
    (e is ExtensionTypeElement || e is ClassElement) && e?.name == 'JsonObject';

/// The type of each element [t] iterates, or null when it is not iterable.
DartType? _elementOf(DartType? t) => switch (t) {
  InterfaceType(isDartCoreIterable: true, :final typeArguments) =>
    typeArguments.first,
  InterfaceType(:final allSupertypes) => [
    for (final s in allSupertypes)
      if (s.isDartCoreIterable) s.typeArguments.first,
  ].firstOrNull,
  _ => null,
};

class _NoJsonObjectCheck extends SimpleAstVisitor<void> {
  _NoJsonObjectCheck(this.rule, this.types, {required this.maps});
  final AnalysisRule rule;
  final TypeSystem types;

  /// Whether a test against the bare map is reported too.
  final bool maps;

  @override
  void visitNamedType(NamedType node) {
    if (!_isJsonObject(node.type) && !(maps && _isJsonMap(node.type))) return;
    // Out of every type this one is an argument of, to the whole type and
    // the node that uses it.
    AstNode at = node;
    var whole = node;
    while (true) {
      final p = at.parent;
      if (p is TypeArgumentList) {
        at = p;
      } else if (p is NamedType && at is TypeArgumentList) {
        at = p;
        whole = p;
      } else {
        break;
      }
    }
    // What the test is made on, when the node is a type test at all.
    final (test, value) = switch (at.parent) {
      AsExpression(:final expression, :final type) when type == whole => (
        true,
        expression.staticType,
      ),
      IsExpression(:final expression, :final type) when type == whole => (
        true,
        expression.staticType,
      ),
      final DeclaredVariablePattern p => (true, p.matchedValueType),
      final WildcardPattern p => (true, p.matchedValueType),
      final ObjectPattern p => (true, p.matchedValueType),
      final CastPattern p => (true, p.matchedValueType),
      MethodInvocation(:final methodName, :final realTarget)
          when at is TypeArgumentList &&
              (methodName.name == 'whereType' || methodName.name == 'cast') =>
        (true, _elementOf(realTarget?.staticType)),
      _ => (false, null),
    };
    if (!test) return;
    final tested = whole.type;
    if (value != null &&
        tested != null &&
        types.isSubtypeOf(
          types.promoteToNonNull(value),
          types.promoteToNonNull(tested),
        )) {
      return;
    }
    rule.reportAtNode(whole, arguments: [tested?.getDisplayString() ?? '']);
  }
}

// ---------------------------------------------------------------- strings

/// A string compared with a string literal: `kind == 'mention'`, or a switch
/// whose cases test a string against literals, at the top of a case or inside
/// a record or object pattern (`('mention', _)`, `Event(kind: 'mention')`,
/// `== 'mention'`). The literals are a closed set's values spelled as strings,
/// so the set has no type to switch on exhaustively.
///
/// The value compared may be a `String`, or untyped (`Object?`, `dynamic`):
/// `json['type'] == 'error'` is the same set, read from the wire too late.
///
/// Not reported: inside the members that ARE the wire (`fromJson`, `toJson`,
/// `fromWire`, `toWire`, any `…FromJson`, `…ToJson`, `…FromWire` or
/// `…ToWire`, and any `parse…` or `tryParse…`, closures within them
/// included), against `''` (a test for empty, not a set), or with a
/// `// wire-ok: <why>` on its line or the line above.
class NoStringLiteralCompare extends AnalysisRule {
  static const code = LintCode(
    'no_string_literal_compare',
    "Comparing a string with '{0}': a closed set spelled as strings.",
    correctionMessage:
        'Give the set a type (an enum, or a sealed class when its cases carry '
        'data) and parse it once, in fromJson or a parse. If this is the wire, '
        'write `// wire-ok: <why>` on or above the line.',
  );

  NoStringLiteralCompare()
    : super(
        name: 'no_string_literal_compare',
        description: 'No string compared with a string literal.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(RuleVisitorRegistry r, RuleContext c) {
    if (c.isInTestDirectory) return;
    final v = _NoStringCompare(this);
    r.addBinaryExpression(this, v);
    r.addSwitchStatement(this, v);
    r.addSwitchExpression(this, v);
  }
}

/// A `// wire-ok:` comment followed by a reason.
final _wireOk = RegExp(r'^//\s*wire-ok:\s*\S');

/// Whether a member named [name] turns wire text into types or back. A
/// leading `_` says who may call it, not what it does: `_parseArgs` is one.
/// A per-field converter: `kindFromJson`, `statusToWire`.
final _wireConverterName = RegExp(r'.(From|To)(Json|Wire)$');

bool _isWireMember(String name) {
  final role = name.replaceFirst(RegExp('^_+'), '');
  return const {'fromJson', 'toJson', 'fromWire', 'toWire'}.contains(role) ||
      _wireConverterName.hasMatch(role) ||
      role.startsWith('parse') ||
      role.startsWith('tryParse');
}

/// Whether [node] sits inside a wire member, at any depth.
bool _inWireMember(AstNode node) {
  for (AstNode? p = node.parent; p != null; p = p.parent) {
    final name = switch (p) {
      MethodDeclaration(:final name) => name.lexeme,
      FunctionDeclaration(:final name) => name.lexeme,
      ConstructorDeclaration(:final name?) => name.lexeme,
      _ => null,
    };
    if (name != null && _isWireMember(name)) return true;
  }
  return false;
}

/// A type a string-valued set arrives as: `String`, or one that says nothing.
bool _stringOrUntyped(DartType? t) => switch (t) {
  DynamicType() => true,
  InterfaceType() => t.isDartCoreString || t.isDartCoreObject,
  _ => false,
};

/// The value of [e] when it is a string literal other than `''`.
String? _setLiteral(Expression e) => switch (e) {
  StringLiteral(:final stringValue?) when stringValue.isNotEmpty => stringValue,
  ParenthesizedExpression(:final expression) => _setLiteral(expression),
  _ => null,
};

/// The first non-empty string literal that [p] tests a string value against,
/// at its top or inside a record or object pattern.
String? _literalCase(DartPattern p) => switch (p) {
  ConstantPattern(:final expression)
      when _stringOrUntyped(p.matchedValueType) =>
    _setLiteral(expression),
  RelationalPattern(:final operator, :final operand)
      when (operator.type == TokenType.EQ_EQ ||
              operator.type == TokenType.BANG_EQ) &&
          _stringOrUntyped(p.matchedValueType) =>
    _setLiteral(operand),
  ParenthesizedPattern(:final pattern) ||
  CastPattern(:final pattern) ||
  NullAssertPattern(:final pattern) ||
  NullCheckPattern(:final pattern) => _literalCase(pattern),
  LogicalOrPattern(:final leftOperand, :final rightOperand) ||
  LogicalAndPattern(
    :final leftOperand,
    :final rightOperand,
  ) => _literalCase(leftOperand) ?? _literalCase(rightOperand),
  RecordPattern(:final fields) || ObjectPattern(:final fields) =>
    fields.map((f) => _literalCase(f.pattern)).nonNulls.firstOrNull,
  // A map or list pattern's literals are keys and elements of the wire
  // shape, which the rule leaves to fromJson; the rest test no string value.
  ConstantPattern() ||
  RelationalPattern() ||
  AssignedVariablePattern() ||
  DeclaredVariablePattern() ||
  ListPattern() ||
  MapPattern() ||
  WildcardPattern() => null,
};

class _NoStringCompare extends SimpleAstVisitor<void> {
  _NoStringCompare(this.rule);
  final AnalysisRule rule;
  final _reasons = _Reasons(_wireOk);

  void _report(AstNode at, String literal) {
    if (_inWireMember(at) || _reasons.cover(at, at.offset)) return;
    rule.reportAtNode(at, arguments: [literal]);
  }

  @override
  void visitBinaryExpression(BinaryExpression node) {
    final op = node.operator.type;
    if (op != TokenType.EQ_EQ && op != TokenType.BANG_EQ) return;
    final (value, literal) = switch ((
      _setLiteral(node.leftOperand),
      _setLiteral(node.rightOperand),
    )) {
      (final String l, null) => (node.rightOperand, l),
      (null, final String r) => (node.leftOperand, r),
      _ => (null, null),
    };
    if (value == null || literal == null) return;
    if (!_stringOrUntyped(value.staticType)) return;
    _report(node, literal);
  }

  /// One report per switch, at what it switches on: the cases are one set.
  void _switch(Expression on, Iterable<DartPattern> cases) {
    for (final p in cases) {
      if (_literalCase(p) case final literal?) return _report(on, literal);
    }
  }

  @override
  void visitSwitchStatement(SwitchStatement node) => _switch(node.expression, [
    for (final m in node.members)
      if (m is SwitchPatternCase) m.guardedPattern.pattern,
  ]);

  @override
  void visitSwitchExpression(SwitchExpression node) => _switch(
    node.expression,
    [for (final c in node.cases) c.guardedPattern.pattern],
  );
}

// ---------------------------------------------------------------- tests

/// An annotation that resolves to `visibleForTesting` from `package:meta`
/// (which Flutter's `foundation` re-exports). The analyzer reports only a
/// call to such a member from outside the tests, never the annotation, so a
/// member opened for a test alone goes unnoticed.
class NoVisibleForTesting extends AnalysisRule {
  static const code = LintCode(
    'no_visible_for_testing',
    "Don't open a member to tests with `@visibleForTesting`.",
    correctionMessage:
        'Give the class what it depends on (a clock, a process launcher, a '
        'client) as an argument with the real one as the default, so the '
        'test passes a fake and drives the path the app runs.',
  );

  NoVisibleForTesting()
    : super(
        name: 'no_visible_for_testing',
        description: 'No @visibleForTesting.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(RuleVisitorRegistry r, RuleContext c) {
    if (c.isInTestDirectory) return;
    r.addAnnotation(this, _NoVisibleForTesting(this));
  }
}

class _NoVisibleForTesting extends SimpleAstVisitor<void> {
  _NoVisibleForTesting(this.rule);
  final AnalysisRule rule;

  @override
  void visitAnnotation(Annotation node) {
    if (node.elementAnnotation?.isVisibleForTesting ?? false) {
      rule.reportAtNode(node);
    }
  }
}
