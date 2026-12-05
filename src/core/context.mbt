///|
/// Creates a new QuickJS context from the given runtime.
///
/// Most code should prefer `Runtime::new_context()`, which reads more
/// naturally at the call site while producing the same result.
#deprecated("Use Runtime::new_context() instead", skip_current_package=true)
pub fn Context::new(runtime : Runtime) -> Context {
  quickjs_context_new(runtime)
}

///|
/// Creates a context with no JavaScript intrinsics installed.
///
/// Use `Context::add_intrinsic()` or `Runtime::new_context_with_intrinsics()`
/// to decide exactly which standard library objects untrusted scripts can see.
pub fn Context::new_raw(runtime : Runtime) -> Context {
  quickjs_context_new_raw(runtime)
}

///|
/// Adds one named intrinsic to this context.
///
/// Supported names are `base`, `date`, `eval`, `string_normalize`,
/// `regexp_compiler`, `regexp`, `json`, `proxy`, `map_set`, `typed_arrays`,
/// `promise`, and `weak_ref`. Returns `false` for an unknown name.
pub fn Context::add_intrinsic(self : Context, name : String) -> Bool {
  let name_bytes = @ffi.to_cstr(name)
  quickjs_context_add_intrinsic(self, name_bytes, cstr_len(name_bytes)) == 0
}

///|
/// Creates a context with only the listed intrinsics.
///
/// This is the recommended way to build a sandbox: start with `["base"]` and
/// add only what the plugin actually needs. An unknown name returns `Err`.
pub fn Runtime::new_context_with_intrinsics(
  self : Runtime,
  names : Array[String],
) -> Result[Context, QuickJsError] {
  let context = Context::new_raw(self)
  for name in names {
    if !context.add_intrinsic(name) {
      context.destroy()
      return Err(QuickJsError::new("unknown QuickJS intrinsic: \{name}"))
    }
  }
  Ok(context)
}

///|
/// Destroys the context and releases its native resources.
///
/// Destroy every `Value` created from this context before destroying the
/// context itself.
pub fn Context::destroy(self : Context) -> Unit {
  quickjs_context_destroy(self)
}

///|
/// Evaluates JavaScript source code and returns the resulting value.
///
/// By default the code is evaluated as a global script with the synthetic file
/// name `<eval>`. Override `filename` for better diagnostics and `flags` when
/// you need module parsing, compile-only mode, or strict execution. The
/// returned handle is always owned by the caller. If evaluation fails, the
/// result is the QuickJS exception sentinel, and the detailed error can be
/// consumed with `Context::get_exception()` or `Context::exception_message()`.
///
/// # Example
/// ```mbt check
/// test {
///   let runtime = @core.Runtime::new()
///   let context = runtime.new_context()
///   let value = context.eval("40 + 2")
///   inspect(value.to_int32(context), content="42")
///   value.destroy()
///   context.destroy()
///   runtime.destroy()
/// }
/// ```
///
/// # Error Handling
/// ```mbt check
/// test {
///   let runtime = @core.Runtime::new()
///   defer runtime.destroy()
///   let context = runtime.new_context()
///   defer context.destroy()
///
///   let failed = context.eval("throw new Error('boom')")
///   inspect(failed.is_exception(), content="true")
///   failed.destroy()
///   inspect(context.exception_message(), content="Error: boom")
/// }
/// ```
pub fn Context::eval(
  self : Context,
  code : String,
  filename~ : String = "<eval>",
  flags~ : Int32 = eval_type_global,
) -> Value {
  let code_bytes = @ffi.to_cstr(code)
  quickjs_context_eval(
    self,
    code_bytes,
    cstr_len(code_bytes),
    @ffi.to_cstr(filename),
    flags,
  )
}

///|
/// Evaluates JavaScript source and returns a typed result.
///
/// Unlike `Context::eval()`, this consumes the pending exception and returns
/// `Err(QuickJsError)` on failure. The caller owns the `Value` in the `Ok`
/// case and should destroy it after use.
pub fn Context::eval_checked(
  self : Context,
  code : String,
  options~ : EvalOptions = EvalOptions::new(),
) -> Result[Value, QuickJsError] {
  let value = self.eval(code, filename=options.filename, flags=options.flags)
  if value.is_exception() {
    let error = error_from_context(self)
    value.destroy()
    Err(error)
  } else {
    Ok(value)
  }
}

///|
/// Parses JSON text and returns a typed result.
pub fn Context::parse_json_checked(
  self : Context,
  text : String,
  filename~ : String = "<json>",
) -> Result[Value, QuickJsError] {
  let value = self.parse_json(text, filename~)
  if value.is_exception() {
    let error = error_from_context(self)
    value.destroy()
    Err(error)
  } else {
    Ok(value)
  }
}

///|
/// Converts a value to a string, reporting coercion failures.
///
/// This preserves embedded NUL bytes because the conversion reads the exact
/// QuickJS string length instead of stopping at the first zero byte.
pub fn Context::try_to_string(
  self : Context,
  value : Value,
) -> Result[String, QuickJsError] {
  let length = Ref(0)
  let bytes = quickjs_value_to_bytes_exact(self, value, length)
  if quickjs_context_has_exception(self) {
    Err(error_from_context(self))
  } else {
    Ok(decode_utf8(bytes[0:length.val]))
  }
}

///|
/// Evaluates `code`, passes the result to `f`, and always destroys the value.
///
/// This is the recommended scope helper for one-shot evaluations because it
/// keeps the explicit `Value` lifetime correct even when `f` returns early.
pub fn[T] Context::with_eval(
  self : Context,
  code : String,
  f : (Value) -> T,
  filename~ : String = "<eval>",
  flags~ : Int32 = eval_type_global,
) -> T {
  let value = self.eval(code, filename~, flags~)
  defer value.destroy()
  f(value)
}

///|
/// Defines a JavaScript global function whose implementation runs in MoonBit.
///
/// `name` may contain dots to create a nested path such as `Fus.hostCall`.
/// Intermediate objects are created when they are missing. Installing the
/// same name again replaces the previous callback.
///
/// The callback receives the registered function name and a JSON array string
/// containing all JavaScript arguments. It must return UTF-8 JSON text, which
/// QuickJS parses into the JavaScript value returned to the script. Returning
/// malformed JSON surfaces as a normal QuickJS exception at the call site.
///
/// Returns `true` when the function was installed and `false` when QuickJS
/// could not allocate or attach it. On failure the context exception state may
/// contain a more detailed message.
///
/// # Example
/// ```mbt check
/// test {
///   let runtime = @core.Runtime::new()
///   defer runtime.destroy()
///   let context = runtime.new_context()
///   defer context.destroy()
///
///   let installed = context.define_host_function("hostCall", fn(name, args) {
///     ignore(name)
///     ignore(args)
///     "{\"count\":1}"
///   })
///   assert_true(installed)
///
///   let value = context.eval("hostCall().count")
///   defer value.destroy()
///   inspect(value.to_int32(context), content="1")
/// }
/// ```
pub fn Context::define_host_function(
  self : Context,
  name : String,
  callback : (String, String) -> String,
) -> Bool {
  let adapted : (Bytes, Bytes) -> Bytes = fn(name, args) {
    @ffi.to_cstr(callback(@ffi.from_cstr(name), @ffi.from_cstr(args)))
  }
  let name_bytes = @ffi.to_cstr(name)
  quickjs_context_define_host_function(
    self,
    name_bytes,
    cstr_len(name_bytes),
    fn(callback, name, args) { callback(name, args) },
    adapted,
  ) ==
  0
}

///|
/// Returns the context global object.
///
/// Use this when you want to install host data or functions onto the global
/// scope before evaluating more code. The caller owns the returned handle and
/// should destroy it after use.
///
/// # Example
/// ```mbt check
/// test {
///   let runtime = @core.Runtime::new()
///   defer runtime.destroy()
///   let context = runtime.new_context()
///   defer context.destroy()
///
///   let global = context.global_object()
///   defer global.destroy()
///   let answer = context.new_int32(42)
///   defer answer.destroy()
///
///   ignore(global.set_property(context, "answer", answer))
///
///   let result = context.eval("answer + 1")
///   defer result.destroy()
///   inspect(result.to_int32(context), content="43")
/// }
/// ```
pub fn Context::global_object(self : Context) -> Value {
  quickjs_context_get_global_object(self)
}

///|
/// Retrieves and clears the current pending exception object.
///
/// QuickJS stores only one pending exception per context, so calling this
/// method consumes that exception state. This is the low-level path when you
/// need to inspect exception properties instead of only showing its message.
///
/// # Example
/// ```mbt check
/// test {
///   let runtime = @core.Runtime::new()
///   defer runtime.destroy()
///   let context = runtime.new_context()
///   defer context.destroy()
///
///   let failed = context.eval("throw new Error('boom')")
///   inspect(failed.is_exception(), content="true")
///   failed.destroy()
///
///   let exception = context.get_exception()
///   defer exception.destroy()
///   inspect(exception.to_string_lossy(context), content="Error: boom")
/// }
/// ```
pub fn Context::get_exception(self : Context) -> Value {
  quickjs_context_get_exception(self)
}

///|
/// Retrieves the current pending exception as a human-readable string.
///
/// Like `Context::get_exception()`, this consumes the pending exception from
/// the context. This is convenient for logging, testing, and simple host-side
/// error reporting when you do not need structured access to the exception
/// object.
pub fn Context::exception_message(self : Context) -> String {
  @ffi.from_cstr(quickjs_context_exception_message(self))
}

///|
/// Creates a new plain JavaScript object.
///
/// The returned value behaves like `{}` in JavaScript and is a convenient
/// starting point for `Value::set_property()` calls from MoonBit.
pub fn Context::new_object(self : Context) -> Value {
  quickjs_context_new_object(self)
}

///|
/// Creates a new JavaScript array.
///
/// The returned value behaves like `[]` in JavaScript and can be populated
/// with `Value::set_index()` from host code.
pub fn Context::new_array(self : Context) -> Value {
  quickjs_context_new_array(self)
}

///|
/// Creates a JavaScript string from MoonBit text.
///
/// The returned handle owns a QuickJS string value and must be destroyed by
/// the caller.
pub fn Context::new_string(self : Context, text : String) -> Value {
  let text_bytes = @ffi.to_cstr(text)
  quickjs_context_new_string(self, text_bytes, cstr_len(text_bytes))
}

///|
/// Creates a JavaScript 32-bit integer value.
///
/// This is useful when preparing arguments or object properties from MoonBit
/// without going through JavaScript source text.
pub fn Context::new_int32(self : Context, value : Int32) -> Value {
  quickjs_context_new_int32(self, value)
}

///|
/// Creates a JavaScript floating-point value.
///
/// Use this when the result should preserve fractional data or when JavaScript
/// code expects a non-integer numeric value.
pub fn Context::new_float64(self : Context, value : Double) -> Value {
  quickjs_context_new_float64(self, value)
}

///|
/// Creates a JavaScript boolean value.
///
/// This returns `true` or `false` as a QuickJS handle that can be stored in
/// objects, arrays, or function arguments.
pub fn Context::new_bool(self : Context, value : Bool) -> Value {
  quickjs_context_new_bool(self, value)
}

///|
/// Returns a wrapped JavaScript `null` value.
///
/// This is convenient when populating objects and arrays from MoonBit and you
/// want to represent an explicit JavaScript null rather than an omitted field.
pub fn Context::null(self : Context) -> Value {
  quickjs_context_new_null(self)
}

///|
/// Returns a wrapped JavaScript `undefined` value.
///
/// This is convenient when modeling omitted JavaScript values explicitly while
/// still passing a concrete handle through the host API.
pub fn Context::undefined(self : Context) -> Value {
  quickjs_context_new_undefined(self)
}

///|
/// Parses JSON text into a JavaScript value.
///
/// The returned value can be inspected with the usual property and conversion
/// helpers on `Value`. Parse failures follow the normal QuickJS exception path,
/// so check `Value::is_exception()` when decoding untrusted input.
///
/// # Example
/// ```mbt check
/// test {
///   let runtime = @core.Runtime::new()
///   defer runtime.destroy()
///   let context = runtime.new_context()
///   defer context.destroy()
///
///   let parsed = context.parse_json("{\"name\":\"moonbit\",\"items\":[1,2,3]}")
///   defer parsed.destroy()
///
///   let name = parsed.get_property(context, "name")
///   defer name.destroy()
///   inspect(name.to_string_lossy(context), content="moonbit")
///
///   let items = parsed.get_property(context, "items")
///   defer items.destroy()
///   let third = items.get_index(context, 2)
///   defer third.destroy()
///   inspect(third.to_int32(context), content="3")
/// }
/// ```
pub fn Context::parse_json(
  self : Context,
  text : String,
  filename~ : String = "<json>",
) -> Value {
  let text_bytes = @ffi.to_cstr(text)
  quickjs_context_parse_json(
    self,
    text_bytes,
    cstr_len(text_bytes),
    @ffi.to_cstr(filename),
  )
}

///|
/// Serializes a JavaScript value using `JSON.stringify`.
///
/// The result is itself a JavaScript string value, which you can convert with
/// `Value::to_string_lossy()`. Stringification errors, such as cyclic
/// structures or throwing accessors, surface through the normal exception
/// sentinel.
///
/// # Example
/// ```mbt check
/// test {
///   let runtime = @core.Runtime::new()
///   defer runtime.destroy()
///   let context = runtime.new_context()
///   defer context.destroy()
///
///   let array = context.new_array()
///   defer array.destroy()
///   let first = context.new_string("moon")
///   defer first.destroy()
///   let second = context.new_int32(2)
///   defer second.destroy()
///
///   ignore(array.set_index(context, 0, first))
///   ignore(array.set_index(context, 1, second))
///
///   let json = context.json_stringify(array)
///   defer json.destroy()
///   inspect(json.to_string_lossy(context), content="[\"moon\",2]")
/// }
/// ```
pub fn Context::json_stringify(self : Context, value : Value) -> Value {
  quickjs_context_json_stringify(self, value)
}

///|
/// Converts a JavaScript value to a 32-bit integer.
///
/// This applies QuickJS numeric coercion rules before returning the MoonBit
/// `Int`. Use this when host code wants the converted number immediately
/// without calling the equivalent helper on `Value`.
#deprecated("Use Value::to_int32(context) instead", skip_current_package=true)
pub fn Context::to_int32(self : Context, value : Value) -> Int32 {
  quickjs_value_to_int32(self, value)
}

///|
/// Converts a JavaScript value to a floating-point number.
///
/// This applies QuickJS numeric coercion rules before returning the MoonBit
/// `Double`. It is the direct context-based equivalent of
/// `Value::to_float64(context)`.
#deprecated("Use Value::to_float64(context) instead", skip_current_package=true)
pub fn Context::to_float64(self : Context, value : Value) -> Double {
  quickjs_value_to_float64(self, value)
}

///|
/// Converts a JavaScript value to a boolean.
///
/// This applies JavaScript truthiness rules through QuickJS, so numbers,
/// strings, objects, `null`, and `undefined` behave the same way they would in
/// script code.
#deprecated("Use Value::to_bool(context) instead", skip_current_package=true)
pub fn Context::to_bool(self : Context, value : Value) -> Bool {
  quickjs_value_to_bool(self, value)
}

///|
/// Converts a JavaScript value to a string using QuickJS coercion.
///
/// This is a lossy host-facing conversion that always returns a MoonBit
/// `String`. It is especially useful for diagnostics, test assertions, and
/// user-facing logging of JavaScript results.
#deprecated("Use Value::to_string_lossy(context) instead", skip_current_package=true)
pub fn Context::to_string_lossy(self : Context, value : Value) -> String {
  value.to_string_lossy(self)
}

///|
/// Returns the state of a JavaScript Promise, or `-1` when `value` is not a
/// Promise. See `promise_state_pending`, `promise_state_fulfilled`, and
/// `promise_state_rejected`.
pub fn Context::promise_state(self : Context, value : Value) -> Int32 {
  quickjs_value_promise_state(self, value)
}

///|
/// Returns the fulfilled value or rejection reason of a settled Promise.
/// The caller owns the returned handle and should destroy it after use.
pub fn Context::promise_result(self : Context, value : Value) -> Value {
  quickjs_value_promise_result(self, value)
}

///|
/// Detaches an `ArrayBuffer` value in place.
pub fn Context::detach_array_buffer(self : Context, value : Value) -> Unit {
  ignore(quickjs_value_detach_array_buffer(self, value))
}

///|
/// Serializes a compiled function or ES module value into QuickJS bytecode.
///
/// Combine `Context::eval(..., flags=eval_type_module | eval_flag_compile_only)`
/// (or use `Context::compile()`) to produce a bytecode payload that can be
/// embedded in a native binary and loaded with `Context::read_object_bytecode()`
/// or `Runtime::set_bytecode_module_loader()`.
pub fn Context::write_object_bytecode(
  self : Context,
  value : Value,
) -> Result[Bytes, QuickJsError] {
  let length = Ref(0)
  let bytes = quickjs_context_write_object_bytecode(self, value, length)
  if length.val < 0 {
    Err(error_from_context(self))
  } else {
    Ok(bytes)
  }
}

///|
/// Compiles JavaScript source code directly to serialized QuickJS bytecode.
///
/// Set `is_module=true` to compile an ES module (whose internal module name is
/// set to `filename` for module graph resolution).
pub fn Context::compile(
  self : Context,
  code : String,
  filename~ : String = "<eval>",
  is_module~ : Bool = false,
) -> Result[Bytes, QuickJsError] {
  let code_bytes = @ffi.to_cstr(code)
  let filename_bytes = @ffi.to_cstr(filename)
  let length = Ref(0)
  let bytes = quickjs_context_compile_bytecode(
    self,
    code_bytes,
    cstr_len(code_bytes),
    filename_bytes,
    if is_module {
      1
    } else {
      0
    },
    length,
  )
  if length.val < 0 {
    Err(error_from_context(self))
  } else {
    Ok(bytes)
  }
}

///|
/// Deserializes QuickJS bytecode back into a compiled function or ES module handle.
///
/// Only load trusted bytecode produced by the exact same QuickJS version. When
/// `rom_data` is `true`, `JS_READ_OBJ_ROM_DATA` is enabled and the owning
/// `Runtime` pins `bytecode` until the runtime is destroyed.
pub fn Context::read_object_bytecode(
  self : Context,
  bytecode : Bytes,
  rom_data~ : Bool = false,
) -> Result[Value, QuickJsError] {
  let value = quickjs_context_read_object_bytecode(
    self,
    bytecode,
    bytecode.length(),
    if rom_data {
      1
    } else {
      0
    },
  )
  if value.is_exception() {
    value.destroy()
    Err(error_from_context(self))
  } else {
    Ok(value)
  }
}

///|
/// Resolves (for ES modules) and evaluates a compiled function or module handle.
///
/// The caller retains ownership of `func_obj` (for example, to retrieve exports
/// via `Context::module_namespace(func_obj)` after evaluating an ES module) and
/// should still destroy both `func_obj` and the returned result handle.
pub fn Context::eval_function(
  self : Context,
  func_obj : Value,
) -> Result[Value, QuickJsError] {
  let value = quickjs_context_eval_function(self, func_obj)
  if value.is_exception() {
    value.destroy()
    Err(error_from_context(self))
  } else {
    Ok(value)
  }
}

///|
/// Deserializes and evaluates QuickJS bytecode in a single call.
pub fn Context::eval_bytecode(
  self : Context,
  bytecode : Bytes,
  rom_data~ : Bool = false,
) -> Result[Value, QuickJsError] {
  match self.read_object_bytecode(bytecode, rom_data~) {
    Err(err) => Err(err)
    Ok(func_obj) => {
      defer func_obj.destroy()
      self.eval_function(func_obj)
    }
  }
}

///|
/// Returns the module namespace object (`default` and named exports) for a
/// compiled and evaluated ES module handle.
pub fn Context::module_namespace(
  self : Context,
  module_value : Value,
) -> Result[Value, QuickJsError] {
  let ns = quickjs_context_module_namespace(self, module_value)
  if ns.is_exception() {
    ns.destroy()
    Err(error_from_context(self))
  } else {
    Ok(ns)
  }
}

///|
/// Creates a JavaScript `ArrayBuffer` containing a copy of `data`.
pub fn Context::new_array_buffer(self : Context, data : Bytes) -> Value {
  quickjs_context_new_array_buffer(self, data, data.length())
}

///|
/// Creates a JavaScript `Uint8Array` containing a copy of `data`.
pub fn Context::new_uint8_array(self : Context, data : Bytes) -> Value {
  quickjs_context_new_uint8_array(self, data, data.length())
}

///|
/// Creates a pending JavaScript Promise along with its `(resolve, reject)`
/// functions.
///
/// The caller owns all three returned `Value` handles `(promise, resolve, reject)`
/// and must destroy each one when finished.
pub fn Context::new_promise_capability(
  self : Context,
) -> Result[(Value, Value, Value), QuickJsError] {
  let tuple = quickjs_context_new_promise_capability(self)
  if tuple.is_exception() {
    tuple.destroy()
    return Err(error_from_context(self))
  }
  defer tuple.destroy()
  let promise = tuple.get_index(self, 0)
  let resolve = tuple.get_index(self, 1)
  let reject = tuple.get_index(self, 2)
  Ok((promise, resolve, reject))
}

///|
/// Creates a JavaScript `Error` object with the given message.
pub fn Context::new_error(self : Context, message : String) -> Value {
  let msg_bytes = @ffi.to_cstr(message)
  quickjs_context_new_error(self, msg_bytes, cstr_len(msg_bytes))
}

///|
/// Throws a JavaScript `Error` on this context and returns the QuickJS
/// exception sentinel value.
pub fn Context::throw_error(self : Context, message : String) -> Value {
  let msg_bytes = @ffi.to_cstr(message)
  quickjs_context_throw_error(self, msg_bytes, cstr_len(msg_bytes))
}

///|
/// Adapts a Value-level MoonBit callback into the low-level C trampoline shape.
fn adapt_value_callback(
  callback : (Context, Value, Array[Value]) -> Result[Value, String],
) -> (Context, Value, Value, Int32) -> Value {
  fn(ctx, this_val, args_array, argc) {
    let args : Array[Value] = Array(capacity=argc)
    for i = 0; i < argc; i = i + 1 {
      args.push(args_array.get_index(ctx, i.reinterpret_as_uint()))
    }
    defer (for arg in args {
      arg.destroy()
    })
    match callback(ctx, this_val, args) {
      Ok(result) => {
        let out = result.dup()
        result.destroy()
        out
      }
      Err(message) => ctx.throw_error(message)
    }
  }
}

///|
/// Creates a JavaScript function backed by a Value-level MoonBit callback.
///
/// Unlike `Context::define_host_function()`, arguments and return values are
/// passed directly as `Value` handles with zero JSON serialization, supporting
/// `Uint8Array`, `ArrayBuffer`, `Promise`, objects, and functions. Returning
/// `Err(message)` throws a JavaScript `Error` at the call site.
///
/// The `this_val` and `args` handles passed to `callback` are borrowed for the
/// duration of the call; returning one of them directly is safe, and retaining
/// one beyond the callback requires calling `.dup()`.
pub fn Context::new_function(
  self : Context,
  name : String,
  callback : (Context, Value, Array[Value]) -> Result[Value, String],
) -> Value {
  let name_bytes = @ffi.to_cstr(name)
  let adapted = adapt_value_callback(callback)
  quickjs_context_new_function(
    self,
    name_bytes,
    cstr_len(name_bytes),
    fn(handler, ctx, this_val, args_array, argc) {
      handler(ctx, this_val, args_array, argc)
    },
    adapted,
  )
}

///|
/// Installs a Value-level MoonBit callback at a global or dotted path (for
/// example `"__ciallo.fetch"`).
pub fn Context::define_function(
  self : Context,
  path : String,
  callback : (Context, Value, Array[Value]) -> Result[Value, String],
) -> Bool {
  let path_bytes = @ffi.to_cstr(path)
  let adapted = adapt_value_callback(callback)
  quickjs_context_define_function(
    self,
    path_bytes,
    cstr_len(path_bytes),
    fn(handler, ctx, this_val, args_array, argc) {
      handler(ctx, this_val, args_array, argc)
    },
    adapted,
  ) ==
  0
}
