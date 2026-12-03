name = "unmbt/quickjs_examples"

version = "0.1.0"

// Resolved from the workspace member (the package under development), so the
// examples exercise the QuickJS C sources compiled as native stubs.
import {
  "unmbt/quickjs@0.3.1-dev.20261128",
}

readme = "README.md"

repository = "https://github.com/unmbt/moonbit-quickjs/tree/unmbt/latest/examples"

license = "MIT"

keywords = [ "quickjs", "examples", "ffi", "native" ]

description = "Runnable examples for unmbt/quickjs."

preferred_target = "native"

supported_targets = "+native"

source = "."
