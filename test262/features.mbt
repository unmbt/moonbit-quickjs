///|
/// Features skipped either because QuickJS master (`1febd3c`) does not
/// implement them (matching upstream `test262.conf`) or because they depend on
/// native host hooks (`$262.createRealm`, `$262.gc`, `$262.agent`,
/// `IsHTMLDDA`, `import-bytes`/`import-text` host loader, or OS Atomics
/// disabled on Windows).
let skipped_features : Array[String] = [
  // Skipped in upstream QuickJS master test262.conf
  "canonical-tz", "decorators", "import-defer", "legacy-regexp", "ShadowRealm", "source-phase-imports",
  "source-phase-imports-module-source", "tail-call-optimization",
  // Require C-level $262 host hooks, custom import loaders, or OS threads / Atomics (disabled on Windows)
   "Atomics", "Atomics.pause", "Atomics.waitAsync", "SharedArrayBuffer", "cross-realm",
  "IsHTMLDDA", "host-gc-required", "import-bytes", "import-text",
]

///|
/// Temporal / Intl features that are only available when QuickJS is compiled
/// with `CONFIG_TEMPORAL_INTL` (GCC/Clang with native 128-bit integers).
let temporal_intl_features : Array[String] = [
  "Intl-enumeration", "intl-normative-optional", "Intl.DateTimeFormat-datetimestyle",
  "Intl.DateTimeFormat-dayPeriod", "Intl.DateTimeFormat-extend-timezonename", "Intl.DateTimeFormat-formatRange",
  "Intl.DateTimeFormat-fractionalSecondDigits", "Intl.DisplayNames", "Intl.DisplayNames-v2",
  "Intl.DurationFormat", "Intl.Era-monthcode", "Intl.ListFormat", "Intl.Locale",
  "Intl.Locale-info", "Intl.NumberFormat-unified", "Intl.NumberFormat-v3", "Intl.RelativeTimeFormat",
  "Intl.Segmenter", "Temporal",
]

///|
/// Paths explicitly excluded in upstream `bellard/quickjs` `test262.conf`
/// `[exclude]` (incompatible `caller` checks, intentional eval/assignment order
/// exclusions, and non-standard SpiderMonkey staging tests).
let upstream_excluded_suffixes : Array[String] = [
  "built-ins/Function/prototype/restricted-property-caller.js", "built-ins/Function/prototype/restricted-property-arguments.js",
  "built-ins/ThrowTypeError/unique-per-realm-function-proto.js", "language/identifier-resolution/assign-to-global-undefined.js",
  "language/expressions/assignment/S11.13.1_A6_T1.js", "language/expressions/assignment/S11.13.1_A6_T2.js",
  "language/expressions/compound-assignment/S11.13.2_A6.1_T1.js", "language/expressions/compound-assignment/S11.13.2_A6.2_T1.js",
  "language/expressions/compound-assignment/S11.13.2_A6.3_T1.js", "language/expressions/compound-assignment/S11.13.2_A6.4_T1.js",
  "language/expressions/compound-assignment/S11.13.2_A6.5_T1.js", "language/expressions/compound-assignment/S11.13.2_A6.6_T1.js",
  "language/expressions/compound-assignment/S11.13.2_A6.7_T1.js", "language/expressions/compound-assignment/S11.13.2_A6.8_T1.js",
  "language/expressions/compound-assignment/S11.13.2_A6.9_T1.js", "language/expressions/compound-assignment/S11.13.2_A6.10_T1.js",
  "language/expressions/compound-assignment/S11.13.2_A6.11_T1.js", "staging/sm/Array/frozen-dense-array.js",
  "staging/sm/Iterator/from/wrap-next-not-object-throws.js", "staging/sm/extensions/censor-strict-caller.js",
  "staging/sm/JSON/parse-with-source.js", "staging/sm/Function/builtin-no-construct.js",
  "staging/sm/Function/function-caller-restrictions.js", "staging/sm/Function/function-toString-builtin-name.js",
  "staging/sm/extensions/arguments-property-access-in-function.js", "staging/sm/extensions/function-caller-skips-eval-frames.js",
  "staging/sm/extensions/function-properties.js", "staging/sm/regress/regress-577648-1.js",
  "staging/sm/regress/regress-577648-2.js", "staging/sm/regress/regress-584355.js",
  "staging/sm/regress/regress-586482-1.js", "staging/sm/regress/regress-586482-2.js",
  "staging/sm/regress/regress-586482-3.js", "staging/sm/regress/regress-586482-4.js",
  "staging/sm/regress/regress-699682.js", "staging/sm/RegExp/toString.js", "staging/sm/RegExp/source.js",
  "staging/sm/RegExp/escape.js", "staging/sm/statements/regress-642975.js", "staging/sm/syntax/syntax-parsed-arrow-then-directive.js",
  "staging/sm/Function/function-toString-builtin.js", "staging/sm/Date/dst-offset-caching-1-of-8.js",
  "staging/sm/Date/dst-offset-caching-2-of-8.js", "staging/sm/Date/dst-offset-caching-3-of-8.js",
  "staging/sm/Date/dst-offset-caching-4-of-8.js", "staging/sm/Date/dst-offset-caching-5-of-8.js",
  "staging/sm/Date/dst-offset-caching-6-of-8.js", "staging/sm/Date/dst-offset-caching-7-of-8.js",
  "staging/sm/Date/dst-offset-caching-8-of-8.js",
]

///|
/// Returns a skip reason if the test case cannot or should not be executed
/// by this MoonBit QuickJS runner, or `None` if it should run.
pub fn skip_reason(
  path : String,
  source : String,
  meta : TestMetadata,
) -> String? {
  let has_ti = @quickjs.has_temporal_intl()
  let normalized = path.replace_all(old="\\", new="/")
  if normalized.contains("_FIXTURE") {
    return Some("fixture")
  }
  if !has_ti &&
    (normalized.contains("/intl402/") || normalized.has_prefix("intl402/")) {
    return Some("intl402")
  }
  for suffix in upstream_excluded_suffixes {
    if normalized.has_suffix(suffix) {
      return Some("upstream-exclude")
    }
  }
  if meta.has_flag("non-deterministic") {
    return Some("flag:non-deterministic")
  }
  for feature in meta.features {
    if skipped_features.contains(feature) {
      return Some("feature:\{feature}")
    }
    if feature.has_prefix("decorators") {
      return Some("feature:\{feature}")
    }
    if !has_ti &&
      (
        temporal_intl_features.contains(feature) ||
        feature.has_prefix("Intl.") ||
        feature.has_prefix("Temporal.")
      ) {
      return Some("feature:\{feature}")
    }
  }
  // Skip tests depending on C-level $262 host hooks not exposed to JS yet.
  if meta.includes.contains("detachArrayBuffer.js") ||
    source.contains("$262.detachArrayBuffer") {
    return Some("host:$262.detachArrayBuffer")
  }
  if source.contains("$262.evalScript") {
    return Some("host:$262.evalScript")
  }
  if source.contains("$262.createRealm") {
    return Some("host:$262.createRealm")
  }
  if source.contains("$262.agent") {
    return Some("host:$262.agent")
  }
  if source.contains("$262.gc") {
    return Some("host:$262.gc")
  }
  if source.contains("$262.IsHTMLDDA") {
    return Some("host:$262.IsHTMLDDA")
  }
  None
}
