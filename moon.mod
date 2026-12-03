name = "unmbt/quickjs"

version = "0.3.1-dev.20261128"

readme = "README.mbt.md"

import {
  "moonbit-community/ffi@0.1.14",
}

repository = "https://github.com/unmbt/moonbit-quickjs"

license = "MIT"

keywords = [ "quickjs", "javascript", "ffi", "native" ]

description = "MoonBit bindings for the QuickJS JavaScript engine."

warnings = ""

preferred_target = "native"

source = "src"

options(
  supported_targets: "+native",
)
