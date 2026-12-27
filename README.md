# is_lint_rules

intersyntactic's analyzer plugin. It registers every rule of
[enspyr_lint_rules](https://pub.dev/packages/enspyr_lint_rules), the checks
for stricter Dart, beside intersyntactic's own, so a package loads one plugin
entry for both. A package outside intersyntactic loads enspyr_lint_rules
instead.

## Using it

Add a `plugins:` section to `analysis_options.yaml`. You don't add it to
`pubspec.yaml`: the analysis server resolves a plugin in a package of its own,
so its `analyzer` pin never enters your solve.

`plugins:` goes at the top level, at column 0 beside `analyzer:` and
`linter:`. Nested under `analyzer:` it is the old plugin system: the rules
never run, `dart analyze` warns `analysis_options_deprecated_plugins`, and
nothing else says so.

Every rule is a lint, off until you turn it on, so name each one under
`diagnostics:`:

```yaml
plugins:
  is_lint_rules:
    version: ^0.1.14
    diagnostics:
      no_dynamic: true
      no_cast_from_untyped: true
      no_int_or_double_test_on_untyped: true
      no_default_on_closed_type: true
      no_ignore_comment: true
      no_json_object_check: true
      no_string_literal_compare: true
      no_visible_for_testing: true
      no_export_of_another_package: true
      no_format_exception_but_refusal: true
      no_bound_catch_but_refusal: true
```

The analyzer says nothing about a rule name it does not know, so a misspelled
`no_dynamc: true` turns nothing on and analysis still says "No issues found".
Copy the names from here.

Give every package you open in one editor window the same `version:` range.
The analysis server builds a separate copy of the plugin for each distinct
plugin entry it sees, for every package in the window, so five ranges across
fifty packages means hundreds of builds, and diagnostics stall while it works
through them.

So every package uses `^0.1.14`, exactly as written. Its floor is the first
version that has every rule in the block above: an older plugin, resolved
offline or from a cache, doesn't know the newer names and reports nothing for
them. Each time the server
starts the plugin it runs `dart pub upgrade`, so a later 0.1.x arrives without
a change here; a different string only adds builds.
A running server keeps the plugin it started with, so after a release restart
it, or the editor reports clean where CI, starting fresh, does not. When 0.2.0
ships, every package moves to `^0.2.0` together.

Restart the analysis server after changing the plugin's entry. `dart analyze`
reports the rules too, as infos, so pass `--fatal-infos` for them to fail it.

"No issues found" can't tell you the plugin ran. To check that it does, add
this to any file under `lib/`:

```dart
export 'package:not_a_dependency/probe.dart';

dynamic probe() => 0;
Never refusalProbe(String sent) => throw FormatException(sent);
```

`dart analyze` must report the export as `no_export_of_another_package`
(beside the analyzer's own `uri_does_not_exist`), `probe` as `no_dynamic` and
`refusalProbe` as `no_format_exception_but_refusal`. A plugin that reports only
some of them is older than the range: it resolved offline or from a cache.
Delete the probe once all three are reported.

Run `dart analyze` from inside each package, or name the package's folder
(`dart analyze packages/a`). Run on a folder above a package, it can leave out
the plugin's findings for that package, every time for a Flutter package, and
still say "No issues found"; see https://github.com/dart-lang/sdk/issues/65228.

No rule reports in a package's test directories (`test/`, `integration_test/`,
`test_driver/`): a test builds bad input on purpose, and casting a fixture is
how it says what it expects.

## The rules

The general rules come from enspyr_lint_rules; its
[README](https://github.com/enspyrco/enspyr_lint_rules#the-rules) says what
each one reports and why. intersyntactic's own follow.

### Refusals

Two refusals can't carry text a sender wrote:
[is_refusal_vocabulary](https://pub.dev/packages/is_refusal_vocabulary)'s
`Refusal`, whose words come only from enums, and
[checked_json](https://pub.dev/packages/checked_json)'s `JsonFieldException`
from 0.7.0, whose wording is a constant `WantedPhrase`. These two rules close
the ways around them. Each is known by its name and package, so a home-made
one doesn't count, and a `JsonFieldException` counts only when none of its
public constructors takes a `String`: before 0.7.0, `JsonFieldException.at`
took any string.

They apply in every package that turns them on, whether or not it uses
either type. They arrived in 0.1.13. For code that really must, write `// refusal-ok: <why>` at the
end of the line or in the comment just above it.

Together they cover the `FormatException` family, not every way sent text
can travel:

- An `Error` carries it too: `ArgumentError.value(sent)` keeps the value and
  prints it. Turn on the analyzer's own `avoid_catching_errors` (and
  `avoid_catches_without_on_clauses`) beside these rules, as errors.
- An exception from another package can build its message from the input,
  and no rule can tell that from one that doesn't. A runtime test that plants
  a marker in each field a sender writes, and finds it in no refusal, covers
  that half.

#### `no_format_exception_but_refusal`

A `FormatException` built or its constructor torn off, or one of any subtype,
other than a `Refusal` or a `JsonFieldException` from checked_json 0.7.0 on.
Its message is any string, so it can hold sent text. Throw a `Refusal`, or let
checked_json's readers refuse.

#### `no_bound_catch_but_refusal`

A catch that binds the exception to a variable when what it catches could
be a `FormatException` other than a `Refusal` or a `JsonFieldException`
from checked_json 0.7.0 on: a catch-all, `Object`,
`Exception`, or a subtype of `FormatException`. Once bound, the message can
be passed on. An exception that can't be a `FormatException`, such as a
`FileSystemException`, holds no refusal and isn't reported. A catch that binds
nothing (`on FormatException { … }`, or `catch (_)`) passes nothing on and
is allowed. Where the message really must be read, such as a CLI printing a
config error to the person who wrote the config, give the catch a
`// refusal-ok: <why>`.
