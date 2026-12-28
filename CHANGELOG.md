## 0.1.14

- Depends on enspyr_lint_rules ^0.1.2, so `no_export_of_another_package` is
  always there: no `export` of another package's `package:` URI. The
  README's `version:` range moves to `^0.1.14`, the first version that has
  every rule its options block names.
- `no_format_exception_but_refusal` reports a constructor called or torn off
  by dot shorthand too: `.new(sent)`, `.new.call(sent)`.

## 0.1.13

- intersyntactic's first rules, `no_format_exception_but_refusal` and
  `no_bound_catch_but_refusal`, keep sent text out of refusals: no
  `FormatException` built or bound in a catch but is_refusal_vocabulary's
  `Refusal` or checked_json's `JsonFieldException` from 0.7.0. Like every
  rule here they're off until a package turns them on, and then they apply
  whether or not it uses either type. `// refusal-ok: <why>` covers a real
  need.
- Depends on enspyr_lint_rules ^0.1.1, for its reason comments
  (`// refusal-ok: <why>`).

## 0.1.12

- The general rules now come from enspyr_lint_rules 0.1.x, which this
  package depends on and registers. Their names, options and findings are
  unchanged, so a package's `analysis_options.yaml` stays as it is.

## 0.1.11

- Depends on analyzer 14.8.0, analysis_server_plugin 0.3.27 and (for tests)
  analyzer_testing 0.4.6. No rule changes.

## 0.1.10

- A reason marker (`cast-ok:`, `number-test-ok:`, `wire-ok:`) on its own
  line now covers the code below the whole run of comment lines it opens,
  so a reason can take two lines. A blank line still ends the run, and a
  marker after code still covers only its own line.

## 0.1.9

- `no_int_or_double_test_on_untyped` reports `is int` on any value that could
  be a double and `is double` on any that could be an int, so a typed `num`,
  a type parameter bounded by `num` and `is double` on an `int` are reported
  too. A computed number splits like a decoded one: `(4 / 2) is int` is true
  on the web and false on the VM. A value that can hold no number, such as
  a `List<Object?>`, is no longer reported.
- README: leave that rule off in a package that never compiles to the web.
  The options block asks for `^0.1.9`.

## 0.1.8

- `no_json_object_check` no longer reports a test on a value whose type can
  hold no map, such as a `JsonObject` case in a switch over a sealed
  `JsonValue`. Such a value came through a checking constructor already. A
  value that can hold a map (`Object?`, `dynamic`, any `Map`, an unbounded
  type parameter) is still reported.

## 0.1.7

- New rule `no_int_or_double_test_on_untyped`: `is int`, `is double` or a
  typed pattern on either, against an untyped value. On the web every
  number is a JS double, so the test answers differently than on the VM.
- README: the options block asks for `^0.1.7`, the first release with the
  new rule.

## 0.1.6

- `no_string_literal_compare` counts a per-field converter as part of the
  wire: a function or method whose name ends in `FromJson`, `ToJson`,
  `FromWire` or `ToWire` (`kindFromJson`, `statusToWire`).

## 0.1.5

- `no_string_literal_compare` finds a literal inside a record or object
  pattern (`('mention', _)`, `Event(kind: 'mention')`) and an `== 'mention'`
  pattern, judging each by the type of the value it tests. Before, a switch
  on anything but a string went unchecked.
- Tests for `no_string_literal_compare`.
- README: give every package opened together the same plugin range.

## 0.1.4

- `no_json_object_check` knows `JsonObject` as a class too, not only as an
  extension type, so it keeps reporting once `checked_json` makes it a class.
  Against a class, a type test on a decoded value never passes.
- Tests for `no_json_object_check` against both shapes of `JsonObject`.

## 0.1.3

- `no_string_literal_compare` advises an enum, or a sealed class when the
  cases carry data. It no longer suggests an extension type, which any
  `String` can be cast to without the parse.

## 0.1.2

- Built on analyzer 14.7.0 and analysis_server_plugin 0.3.26, still pinned
  exactly.

## 0.1.1

- The README says where `plugins:` goes (the top level, not under
  `analyzer:`, where the rules never run) and gives a probe that shows the
  plugin ran.

## 0.1.0

- First release: seven rules, each off until an `analysis_options.yaml`
  turns it on under `plugins: is_lint_rules: diagnostics:`.
  `no_dynamic`, `no_cast_from_untyped`, `no_default_on_closed_type`,
  `no_ignore_comment`, `no_json_object_check`, `no_string_literal_compare`
  and `no_visible_for_testing`. None reports in a test directory.
