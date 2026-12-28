/// The refusal rules know `Refusal` and checked_json's JsonFieldException by
/// name and package, and trust a JsonFieldException only in the shape whose
/// public constructors take no `String` (checked_json 0.7.0 on).
library;

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:is_lint_rules/src/refusal_rules.dart';
import 'package:test/test.dart';

const _vocabulary = '''
enum RefusablePart { name }

abstract interface class RefusableSentence implements Enum {
  String get sentence;
}

// The analyzer's test SDK declares `class FormatException implements
// Exception {}`, with no message.
sealed class Refusal extends FormatException {
  Refusal._();
  factory Refusal.of(RefusablePart part) = RefusalOfPart;
}

final class RefusalOfPart extends Refusal {
  RefusalOfPart(RefusablePart part) : super._();
}

Refusal replacingForeignRefusal(RefusablePart part, void Function() read) {
  try {
    read();
  } on Refusal {
    rethrow;
  } on FormatException {
    throw Refusal.of(part);
  }
  throw Refusal.of(part);
}
''';

/// checked_json from 0.7.0: the wording is a constant WantedPhrase.
const _checkedJson = '''
final class FieldPath {
  const FieldPath._();
  static const root = FieldPath._();
}

final class WantedPhrase {
  const WantedPhrase(this.text);
  final String text;
}

final class JsonFieldException extends FormatException {
  JsonFieldException.at(FieldPath where, WantedPhrase wanted);
}
''';

/// checked_json before 0.7.0: `JsonFieldException.at` took any string.
const _oldCheckedJson = '''
final class FieldPath {
  const FieldPath._();
  static const root = FieldPath._();
}

final class JsonFieldException extends FormatException {
  JsonFieldException.at(FieldPath where, String wanted);
}
''';

/// A rule test whose package can import is_refusal_vocabulary and a
/// checked_json declared by [checkedJson].
class _Check extends AnalysisRuleTest {
  _Check(this.make, this.checkedJson);
  final AbstractAnalysisRule Function() make;
  final String checkedJson;

  @override
  void setUp() {
    rule = make();
    newPackage(
      'is_refusal_vocabulary',
    ).addFile('lib/is_refusal_vocabulary.dart', _vocabulary);
    newPackage('checked_json').addFile('lib/checked_json.dart', checkedJson);
    super.setUp();
  }
}

/// The imports [code] uses.
String _imports(String code) => [
  if (code.contains('JsonFieldException') &&
      !code.contains('class JsonFieldException') &&
      !code.contains('package:checked_json'))
    "import 'package:checked_json/checked_json.dart';\n",
  if (code.contains('RefusablePart'))
    "import 'package:is_refusal_vocabulary/is_refusal_vocabulary.dart';\n",
].join();

/// [code] after the imports it uses, with each `/*!*/x` marking an expected
/// finding at `x`, which runs to the next `/*.*/`.
(String, List<(int, int)>) _marked(String code) {
  final source = StringBuffer(_imports(code));
  final found = <(int, int)>[];
  final parts = code.split(RegExp(r'/\*[!.]\*/'));
  final marks = RegExp(r'/\*[!.]\*/').allMatches(code).toList();
  int? start;
  for (var i = 0; i < parts.length; i++) {
    source.write(parts[i]);
    if (i == marks.length) break;
    if (marks[i].group(0) == '/*!*/') {
      start = source.length;
    } else {
      found.add((start!, source.length - start));
    }
  }
  return (source.toString(), found);
}

void main() {
  late _Check t;
  tearDown(() => t.tearDown());

  Future<void> check(
    AbstractAnalysisRule Function() make,
    String code, {
    String checkedJson = _checkedJson,
  }) async {
    t = _Check(make, checkedJson)..setUp();
    final (source, found) = _marked(code);
    await t.assertDiagnostics(source, [
      for (final (offset, length) in found) t.lint(offset, length),
    ]);
  }

  group('no_format_exception_but_refusal', () {
    NoFormatExceptionButRefusal make() => NoFormatExceptionButRefusal();

    test('reports one built or torn off by dot shorthand', () async {
      await check(make, '''
class Leaky implements FormatException {
  const Leaky();
  const Leaky.named(String sent);
  static Leaky made() => throw 0;
}

Leaky unnamed() => /*!*/.new()/*.*/;
Leaky named(String sent) => /*!*/.named(sent)/*.*/;
Leaky constant() => /*!*/const .named('a')/*.*/;
Leaky tornOff(String sent) => /*!*/.named/*.*/.call(sent);
// refusal-ok: a reason
Leaky excused() => .new();
Leaky method() => .made();
''');
    });

    test('allows a safe refusal built by dot shorthand', () async {
      await check(make, '''
Refusal refusal(RefusablePart part) => .of(part);
JsonFieldException field(FieldPath where, WantedPhrase wanted) =>
    .at(where, wanted);
''');
    });

    test('reports an old JsonFieldException built by dot shorthand', () async {
      await check(make, '''
JsonFieldException field(FieldPath where, String sent) =>
    /*!*/.at(where, sent)/*.*/;
''', checkedJson: _oldCheckedJson);
    });

    test('reports each FormatException built but a safe refusal', () async {
      await check(make, '''
class Leaky extends FormatException {}

final class Refusal extends FormatException {}

a() => /*!*/FormatException()/*.*/;
b() => /*!*/new FormatException()/*.*/;
d() => /*!*/Leaky()/*.*/;
e() => /*!*/Refusal()/*.*/;
f() => /*!*/FormatException.new/*.*/;
''');
    });

    test(
      'allows a Refusal, a JsonFieldException and other exceptions',
      () async {
        await check(make, '''
a() => Refusal.of(RefusablePart.name);
b() => ArgumentError();
d() => RefusalOfPart(RefusablePart.name);
c() => JsonFieldException.at(FieldPath.root, const WantedPhrase('a name'));
''');
      },
    );

    test('reports a JsonFieldException that takes any string', () async {
      await check(
        make,
        checkedJson: _oldCheckedJson,
        "a() => /*!*/JsonFieldException.at(FieldPath.root, 'a name')/*.*/;\n",
      );
    });

    test('reports a home-made JsonFieldException', () async {
      await check(make, '''
final class JsonFieldException extends FormatException {}

a() => /*!*/JsonFieldException()/*.*/;
''');
    });

    test('allows a FormatException with a reason', () async {
      await check(make, '''
// refusal-ok: the usage line names only the flag, which the operator typed.
a() => FormatException();
b() => /*!*/FormatException()/*.*/; // refusal-ok:
''');
    });
  });

  group('no_bound_catch_but_refusal', () {
    NoBoundCatchButRefusal make() => NoBoundCatchButRefusal();

    test('reports each catch binding something but a safe refusal', () async {
      await check(make, '''
final class Refusal extends FormatException {}

void read() {}

a() { try { read(); } on FormatException catch (/*!*/e/*.*/) { print(e); } }
b() { try { read(); } catch (/*!*/e/*.*/) { print(e); } }
c() { try { read(); } on Object catch (/*!*/e/*.*/, s) { print('\$e \$s'); } }
e() { try { read(); } on Refusal catch (/*!*/e/*.*/) { print(e); } }
f() { try { read(); } on Exception catch (/*!*/e/*.*/) { print(e); } }
''');
    });

    test('reports a bound JsonFieldException that takes any string', () async {
      await check(make, checkedJson: _oldCheckedJson, '''
import 'package:checked_json/checked_json.dart';

void read() {}

a() { try { read(); } on JsonFieldException catch (/*!*/e/*.*/) { print(e); } }
''');
    });

    test('allows a bound safe refusal, any unbound catch, and one that '
        'cannot be a FormatException', () async {
      await check(make, '''
void read() {}

a() { try { read(); } on Refusal catch (e) { print(e); } }
b() { try { read(); } on Refusal catch (e, s) { print('\$e \$s'); } }
c() { try { read(); } on FormatException { print('no'); } }
d() { try { read(); } on Refusal { rethrow; } on FormatException {
  throw Refusal.of(RefusablePart.name);
} }
e() { try { read(); } catch (_) {} }
f() { try { read(); } on Gone catch (e) { print(e); } }
g() { try { read(); } on JsonFieldException catch (e) { print(e); } }
h() { try { read(); } on RefusalOfPart catch (e) { print(e); } }

final class Gone implements Exception {}
''');
    });

    test('allows a catch with a reason, at its end or just above', () async {
      await check(make, '''
void read() {}

a() {
  try {
    read();
  } on FormatException catch (e) { // refusal-ok: the CLI prints its config error.
    print(e);
  }
}

b() {
  try {
    read();
  }
  // refusal-ok: the CLI prints its config
  // error to the person who wrote the config.
  on FormatException catch (e) {
    print(e);
  }
}

c() {
  try {
    read();
  } on FormatException catch (/*!*/e/*.*/) { // refusal-ok:
    print(e);
  }
}

d() {
  try {
    read();
  } on FormatException catch (/*!*/e/*.*/) { // cast-ok: wrong marker.
    print(e);
  }
}
''');
    });
  });
}
