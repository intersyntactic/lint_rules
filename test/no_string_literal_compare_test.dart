/// `no_string_literal_compare` finds a string literal wherever a case tests
/// a string value against it, at the top of the case or inside a record or
/// object pattern, and reports once per switch at what it switches on.
library;

import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:is_lint_rules/src/rules.dart';
import 'package:test/test.dart';

class _Check extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = NoStringLiteralCompare();
    super.setUp();
  }
}

void main() {
  late _Check t;
  setUp(() {
    t = _Check()..setUp();
  });
  tearDown(() => t.tearDown());

  /// The switch's value starts right after `switch (`.
  int at(String code, String value) => code.indexOf('switch ($value') + 8;

  group('reports', () {
    test('a literal case on a String', () async {
      const code = '''
String f(String k) => switch (k) { 'a' => 'x', _ => 'y' };
''';
      await t.assertDiagnostics(code, [t.lint(at(code, 'k'), 1)]);
    });

    test('a literal inside a record pattern', () async {
      const code = '''
String f(String k, Object? v) => switch ((k, v)) { ('a', _) => 'x', _ => 'y' };
''';
      await t.assertDiagnostics(code, [t.lint(at(code, '(k, v)'), 6)]);
    });

    test('a literal inside a named record field', () async {
      const code = '''
String f(({String kind, int n}) r) => switch (r) { (kind: 'a', n: _) => 'x', _ => 'y' };
''';
      await t.assertDiagnostics(code, [t.lint(at(code, 'r'), 1)]);
    });

    test('a literal on a String field of an object pattern', () async {
      const code = '''
class K { const K(this.kind); final String kind; }
String f(K k) => switch (k) { K(kind: 'a') => 'x', _ => 'y' };
''';
      await t.assertDiagnostics(code, [t.lint(at(code, 'k'), 1)]);
    });

    test('a literal in a switch statement record case', () async {
      const code = '''
void f(String k, Object? v) {
  switch ((k, v)) {
    case ('a', final _):
      return;
  }
}
''';
      await t.assertDiagnostics(code, [t.lint(at(code, '(k, v)'), 6)]);
    });

    test('a relational == against a literal', () async {
      const code = '''
String f(String k, int n) => switch ((k, n)) { (== 'a', _) => 'x', _ => 'y' };
''';
      await t.assertDiagnostics(code, [t.lint(at(code, '(k, n)'), 6)]);
    });

    test('a name that only contains FromJson', () async {
      const code = '''
String kindFromJsonish(String k) => switch (k) { 'a' => 'x', _ => 'y' };
''';
      await t.assertDiagnostics(code, [t.lint(at(code, 'k'), 1)]);
    });
  });

  group('leaves alone', () {
    test('a record whose literal field is not a string', () async {
      await t.assertNoDiagnostics('''
String f(String k, int n) => switch ((k, n)) { (_, 1) => 'x', _ => 'y' };
''');
    });

    test('a map pattern, which is the wire shape', () async {
      await t.assertNoDiagnostics('''
String f(Map<String, Object?> m) => switch (m) { {'type': 'a'} => 'x', _ => 'y' };
''');
    });

    test('a record pattern in a parse function', () async {
      await t.assertNoDiagnostics('''
String? parseKind(String k, Object? v) => switch ((k, v)) { ('a', _) => 'x', _ => null };
''');
    });

    test('a per-field converter ending in FromJson', () async {
      await t.assertNoDiagnostics('''
enum Kind { a, b }
Kind _kindFromJson(String k) => switch (k) { 'a' => Kind.a, _ => Kind.b };
''');
    });

    test('a method ending in ToWire', () async {
      await t.assertNoDiagnostics('''
class K {
  const K(this.kind);
  final String kind;
  int kindToWire() => switch (kind) { 'a' => 1, _ => 0 };
}
''');
    });

    test('a record pattern under wire-ok', () async {
      await t.assertNoDiagnostics('''
String f(String k, Object? v) =>
    // wire-ok: the tag arrives as JSON text
    switch ((k, v)) { ('a', _) => 'x', _ => 'y' };
''');
    });

    test('an empty-string case', () async {
      await t.assertNoDiagnostics('''
String f(String k, Object? v) => switch ((k, v)) { ('', _) => 'x', _ => 'y' };
''');
    });
  });
}
