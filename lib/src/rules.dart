/// Every rule the plugin registers: enspyr_lint_rules' general rules for
/// stricter Dart, then intersyntactic's own.
library;

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:enspyr_lint_rules/enspyr_lint_rules.dart' as enspyr;

/// Every rule the plugin registers.
final List<AnalysisRule> rules = [...enspyr.rules];
