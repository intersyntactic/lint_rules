/// The refusal rules know `Refusal` by its name and its library, and apply
/// only in a package that depends on is_refusal_vocabulary.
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
final class Refusal extends FormatException {
  Refusal._();
  factory Refusal.of(RefusablePart part) => Refusal._();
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

const _checkedJson = '''
final class JsonFieldException extends FormatException {}
''';

/// A rule test whose package depends on is_refusal_vocabulary when
/// [dependsOnVocabulary] says so.
class _Check extends AnalysisRuleTest {
  _Check(this.make, {this.dependsOnVocabulary = true});
  final AbstractAnalysisRule Function() make;
  final bool dependsOnVocabulary;

  @override
  void setUp() {
    rule = make();
    newPackage(
      'is_refusal_vocabulary',
    ).addFile('lib/is_refusal_vocabulary.dart', _vocabulary);
    newPackage('checked_json').addFile('lib/checked_json.dart', _checkedJson);
    newPackage('is_station_entries').addFile(
      'lib/is_station_entries.dart',
      "export 'package:is_refusal_vocabulary/is_refusal_vocabulary.dart';\n",
    );
    super.setUp();
    newPubspecYamlFile(testPackageRootPath, '''
name: test
dependencies:
${dependsOnVocabulary ? '  is_refusal_vocabulary: any\n' : ''}  checked_json: any
''');
  }
}

/// The imports [code] uses.
String _imports(String code) => [
  if (code.contains('JsonFieldException'))
    "import 'package:checked_json/checked_json.dart';\n",
  if (code.contains('RefusablePart'))
    "import 'package:is_refusal_vocabulary/is_refusal_vocabulary.dart';\n",
].join();

/// [code] after the imports it uses, with each `/*!*/x` marking an expected finding
/// at `x`, which runs to the next `/*.*/`.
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
    bool dependsOnVocabulary = true,
  }) async {
    t = _Check(make, dependsOnVocabulary: dependsOnVocabulary)..setUp();
    final (source, found) = _marked(code);
    await t.assertDiagnostics(source, [
      for (final (offset, length) in found) t.lint(offset, length),
    ]);
  }

  group('no_format_exception_but_refusal', () {
    NoFormatExceptionButRefusal make() => NoFormatExceptionButRefusal();

    test('reports each FormatException built but a Refusal', () async {
      await check(make, '''
class Leaky extends FormatException {}

final class Refusal extends FormatException {}

a() => /*!*/FormatException()/*.*/;
b() => /*!*/new FormatException()/*.*/;
c() => /*!*/JsonFieldException()/*.*/;
d() => /*!*/Leaky()/*.*/;
e() => /*!*/Refusal()/*.*/;
f() => /*!*/FormatException.new/*.*/;
''');
    });

    test('allows a Refusal and other exceptions', () async {
      await check(make, '''
a() => Refusal.of(RefusablePart.name);
b() => ArgumentError();
''');
    });

    test('says nothing in a package without is_refusal_vocabulary', () async {
      await check(
        make,
        dependsOnVocabulary: false,
        "a() => FormatException();\n",
      );
    });

    test('reports where Refusal comes through another package', () async {
      await check(make, dependsOnVocabulary: false, '''
import 'package:is_station_entries/is_station_entries.dart';

void a(Refusal r) => print(r);
b() => /*!*/FormatException()/*.*/;
''');
    });
  });

  group('no_bound_catch_but_refusal', () {
    NoBoundCatchButRefusal make() => NoBoundCatchButRefusal();

    test('reports each catch binding something but a Refusal', () async {
      await check(make, '''
final class Refusal extends FormatException {}

void read() {}

a() { try { read(); } on FormatException catch (/*!*/e/*.*/) { print(e); } }
b() { try { read(); } catch (/*!*/e/*.*/) { print(e); } }
c() { try { read(); } on Object catch (/*!*/e/*.*/, s) { print('\$e \$s'); } }
d() { try { read(); } on JsonFieldException catch (/*!*/e/*.*/) { print(e); } }
e() { try { read(); } on Refusal catch (/*!*/e/*.*/) { print(e); } }
f() { try { read(); } on Exception catch (/*!*/e/*.*/) { print(e); } }
''');
    });

    test('allows a bound Refusal, any unbound catch, and one that cannot be a FormatException', () async {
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

    test('says nothing in a package without is_refusal_vocabulary', () async {
      await check(
        make,
        dependsOnVocabulary: false,
        'a() { try {} catch (e) { print(e); } }\n',
      );
    });
  });
}
