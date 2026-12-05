#include "stub_internal.h"

void moonbit_quickjs_context_finalize(void *self) {
  moonbit_quickjs_context_t *context = self;
  int32_t index;

  if (context == NULL || context->magic != MOONBIT_QUICKJS_CONTEXT_MAGIC) {
    return;
  }

  for (index = 0; index < context->host_callback_count; index++) {
    moonbit_quickjs_host_callback_release(&context->host_callbacks[index]);
  }
  free(context->host_callbacks);
  context->host_callbacks = NULL;
  context->host_callback_count = 0;
  context->host_callback_capacity = 0;

  for (index = 0; index < context->value_host_callback_count; index++) {
    moonbit_quickjs_value_host_callback_release(
      &context->value_host_callbacks[index]
    );
  }
  free(context->value_host_callbacks);
  context->value_host_callbacks = NULL;
  context->value_host_callback_count = 0;
  context->value_host_callback_capacity = 0;

  if (context->owns_context && context->context != NULL &&
      context->runtime_owner != NULL &&
      context->runtime_owner->runtime != NULL) {
    JS_SetContextOpaque(context->context, NULL);
    JS_FreeContext(context->context);
  }
  context->context = NULL;
  if (context->runtime_owner != NULL) {
    moonbit_decref(context->runtime_owner);
    context->runtime_owner = NULL;
  }
  context->magic = 0;
}

moonbit_quickjs_context_t *moonbit_quickjs_make_context(
  JSContext *context,
  moonbit_quickjs_runtime_t *runtime_owner
) {
  moonbit_quickjs_context_t *wrapped;

  if (context == NULL || runtime_owner == NULL) {
    abort();
  }

  wrapped = moonbit_make_external_object(
    moonbit_quickjs_context_finalize,
    sizeof(moonbit_quickjs_context_t)
  );
  wrapped->magic = MOONBIT_QUICKJS_CONTEXT_MAGIC;
  wrapped->owns_context = 1;
  wrapped->context = context;
  wrapped->runtime_owner = runtime_owner;
  wrapped->host_callbacks = NULL;
  wrapped->host_callback_count = 0;
  wrapped->host_callback_capacity = 0;
  wrapped->value_host_callbacks = NULL;
  wrapped->value_host_callback_count = 0;
  wrapped->value_host_callback_capacity = 0;
  moonbit_incref(runtime_owner);
  JS_SetContextOpaque(context, wrapped);
  return wrapped;
}

moonbit_quickjs_context_t *moonbit_quickjs_make_context_alias(
  moonbit_quickjs_context_t *source
) {
  moonbit_quickjs_context_t *alias;

  if (source == NULL || source->magic != MOONBIT_QUICKJS_CONTEXT_MAGIC) {
    abort();
  }
  alias = moonbit_make_external_object(
    moonbit_quickjs_context_finalize,
    sizeof(moonbit_quickjs_context_t)
  );
  alias->magic = MOONBIT_QUICKJS_CONTEXT_MAGIC;
  alias->owns_context = 0;
  alias->context = source->context;
  alias->runtime_owner = source->runtime_owner;
  alias->host_callbacks = NULL;
  alias->host_callback_count = 0;
  alias->host_callback_capacity = 0;
  alias->value_host_callbacks = NULL;
  alias->value_host_callback_count = 0;
  alias->value_host_callback_capacity = 0;
  moonbit_incref(alias->runtime_owner);
  return alias;
}

MOONBIT_FFI_EXPORT moonbit_quickjs_context_t *moonbit_quickjs_context_new(
  moonbit_quickjs_runtime_t *runtime
) {
  JSRuntime *rt = moonbit_quickjs_require_runtime(runtime);
  return moonbit_quickjs_make_context(JS_NewContext(rt), runtime);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_context_t *moonbit_quickjs_context_new_raw(
  moonbit_quickjs_runtime_t *runtime
) {
  JSRuntime *rt = moonbit_quickjs_require_runtime(runtime);
  return moonbit_quickjs_make_context(JS_NewContextRaw(rt), runtime);
}

static int32_t moonbit_quickjs_name_is(
  const char *name,
  int32_t len,
  const char *expected
) {
  size_t expected_len = strlen(expected);

  return len > 0 && (size_t)len == expected_len &&
         memcmp(name, expected, expected_len) == 0;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_context_add_intrinsic(
  moonbit_quickjs_context_t *context,
  const char *name,
  int32_t len
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);

  if (moonbit_quickjs_name_is(name, len, "base")) {
    return JS_AddIntrinsicBaseObjects(ctx);
  }
  if (moonbit_quickjs_name_is(name, len, "date")) {
    return JS_AddIntrinsicDate(ctx);
  }
  if (moonbit_quickjs_name_is(name, len, "eval")) {
    return JS_AddIntrinsicEval(ctx);
  }
  if (moonbit_quickjs_name_is(name, len, "string_normalize")) {
    return JS_AddIntrinsicStringNormalize(ctx);
  }
  if (moonbit_quickjs_name_is(name, len, "regexp_compiler")) {
    JS_AddIntrinsicRegExpCompiler(ctx);
    return 0;
  }
  if (moonbit_quickjs_name_is(name, len, "regexp")) {
    return JS_AddIntrinsicRegExp(ctx);
  }
  if (moonbit_quickjs_name_is(name, len, "json")) {
    return JS_AddIntrinsicJSON(ctx);
  }
  if (moonbit_quickjs_name_is(name, len, "proxy")) {
    return JS_AddIntrinsicProxy(ctx);
  }
  if (moonbit_quickjs_name_is(name, len, "map_set")) {
    return JS_AddIntrinsicMapSet(ctx);
  }
  if (moonbit_quickjs_name_is(name, len, "typed_arrays")) {
    return JS_AddIntrinsicTypedArrays(ctx);
  }
  if (moonbit_quickjs_name_is(name, len, "promise")) {
    return JS_AddIntrinsicPromise(ctx);
  }
  if (moonbit_quickjs_name_is(name, len, "weak_ref")) {
    return JS_AddIntrinsicWeakRef(ctx);
  }
  return -1;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_context_destroy(
  moonbit_quickjs_context_t *context
) {
  moonbit_quickjs_context_finalize(context);
  return 0;
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_eval(
  moonbit_quickjs_context_t *context,
  const char *code,
  int32_t code_len,
  const char *filename,
  int32_t flags
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  JSValue value;

  if ((flags & JS_EVAL_TYPE_MASK) == JS_EVAL_TYPE_MODULE &&
      (flags & JS_EVAL_FLAG_COMPILE_ONLY) == 0) {
    JSValue func_val = JS_Eval(
      ctx,
      code,
      (size_t)code_len,
      filename,
      flags | JS_EVAL_FLAG_COMPILE_ONLY
    );
    if (JS_IsException(func_val)) {
      return moonbit_quickjs_make_value(func_val, context->runtime_owner);
    }
    if (JS_VALUE_GET_TAG(func_val) == JS_TAG_MODULE) {
      if (JS_ResolveModule(ctx, func_val) < 0) {
        JS_FreeValue(ctx, func_val);
        return moonbit_quickjs_make_value(JS_EXCEPTION, context->runtime_owner);
      }
      moonbit_quickjs_set_import_meta(ctx, func_val, 1);
    }
    value = JS_EvalFunction(ctx, func_val);
  } else {
    value = JS_Eval(ctx, code, (size_t)code_len, filename, flags);
  }
  return moonbit_quickjs_make_value(value, context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_get_global_object(
  moonbit_quickjs_context_t *context
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  return moonbit_quickjs_make_value(JS_GetGlobalObject(ctx), context->runtime_owner);
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_context_has_exception(
  moonbit_quickjs_context_t *context
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  return JS_HasException(ctx);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_get_exception(
  moonbit_quickjs_context_t *context
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  return moonbit_quickjs_make_value(JS_GetException(ctx), context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbit_quickjs_context_exception_message(
  moonbit_quickjs_context_t *context
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  JSValue exception = JS_GetException(ctx);
  moonbit_bytes_t bytes = moonbit_quickjs_value_to_bytes(ctx, exception);
  JS_FreeValue(ctx, exception);
  return bytes;
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_new_object(
  moonbit_quickjs_context_t *context
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  return moonbit_quickjs_make_value(JS_NewObject(ctx), context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_new_array(
  moonbit_quickjs_context_t *context
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  return moonbit_quickjs_make_value(JS_NewArray(ctx), context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_new_string(
  moonbit_quickjs_context_t *context,
  const char *text,
  int32_t text_len
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  JSValue value = JS_NewStringLen(ctx, text, (size_t)text_len);
  return moonbit_quickjs_make_value(value, context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_new_int32(
  moonbit_quickjs_context_t *context,
  int32_t value
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  return moonbit_quickjs_make_value(JS_NewInt32(ctx, value), context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_new_float64(
  moonbit_quickjs_context_t *context,
  double value
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  return moonbit_quickjs_make_value(JS_NewFloat64(ctx, value), context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_new_bool(
  moonbit_quickjs_context_t *context,
  int32_t value
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  return moonbit_quickjs_make_value(JS_NewBool(ctx, value), context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_new_null(
  moonbit_quickjs_context_t *context
) {
  moonbit_quickjs_require_context(context);
  return moonbit_quickjs_make_value(JS_NULL, context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_new_undefined(
  moonbit_quickjs_context_t *context
) {
  moonbit_quickjs_require_context(context);
  return moonbit_quickjs_make_value(JS_UNDEFINED, context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_parse_json(
  moonbit_quickjs_context_t *context,
  const char *text,
  int32_t text_len,
  const char *filename
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  JSValue value = JS_ParseJSON(ctx, text, (size_t)text_len, filename);
  return moonbit_quickjs_make_value(value, context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_json_stringify(
  moonbit_quickjs_context_t *context,
  moonbit_quickjs_value_t *value
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  JSValue stringified = JS_JSONStringify(
    ctx,
    moonbit_quickjs_require_value(value),
    JS_UNDEFINED,
    JS_UNDEFINED
  );
  return moonbit_quickjs_make_value(stringified, context->runtime_owner);
}

static int moonbit_quickjs_compile_stub_init(JSContext *ctx, JSModuleDef *m) {
  (void)ctx;
  (void)m;
  return 0;
}

static JSModuleDef *moonbit_quickjs_compile_stub_loader(
  JSContext *ctx,
  const char *module_name,
  void *opaque
) {
  (void)opaque;
  return JS_NewCModule(ctx, module_name, moonbit_quickjs_compile_stub_init);
}

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbit_quickjs_context_compile_bytecode(
  moonbit_quickjs_context_t *context,
  const char *code,
  int32_t code_len,
  const char *filename,
  int32_t is_module,
  int32_t *out_len
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  JSRuntime *tmp_rt = NULL;
  JSContext *compile_ctx = ctx;
  JSValue compiled;
  int eval_flags;
  size_t len = 0;
  uint8_t *buf;
  moonbit_bytes_t bytes;

  if (is_module != 0) {
    /* QuickJS eagerly calls js_resolve_module even under
     * JS_EVAL_FLAG_COMPILE_ONLY, so compile modules inside an isolated
     * runtime with a stub module loader that lets arbitrary import graphs
     * (including forward, virtual, and circular imports) compile cleanly. */
    tmp_rt = JS_NewRuntime();
    if (tmp_rt == NULL) {
      JS_ThrowOutOfMemory(ctx);
      *out_len = -1;
      return moonbit_make_bytes_raw(0);
    }
    JS_SetModuleLoaderFunc(
      tmp_rt,
      NULL,
      moonbit_quickjs_compile_stub_loader,
      NULL
    );
    compile_ctx = JS_NewContext(tmp_rt);
    if (compile_ctx == NULL) {
      JS_FreeRuntime(tmp_rt);
      JS_ThrowOutOfMemory(ctx);
      *out_len = -1;
      return moonbit_make_bytes_raw(0);
    }
    eval_flags = JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY;
  } else {
    eval_flags = JS_EVAL_TYPE_GLOBAL | JS_EVAL_FLAG_COMPILE_ONLY;
  }

  compiled = JS_Eval(
    compile_ctx,
    code != NULL ? code : "",
    code_len > 0 ? (size_t)code_len : 0,
    filename != NULL ? filename : "<eval>",
    eval_flags
  );
  if (JS_IsException(compiled)) {
    if (tmp_rt != NULL) {
      JSValue exc = JS_GetException(compile_ctx);
      const char *msg = JS_ToCString(compile_ctx, exc);
      JS_ThrowSyntaxError(ctx, "%s", msg != NULL ? msg : "module compile error");
      if (msg != NULL) {
        JS_FreeCString(compile_ctx, msg);
      }
      JS_FreeValue(compile_ctx, exc);
      JS_FreeContext(compile_ctx);
      JS_FreeRuntime(tmp_rt);
    }
    *out_len = -1;
    return moonbit_make_bytes_raw(0);
  }

  buf = JS_WriteObject(compile_ctx, &len, compiled, JS_WRITE_OBJ_BYTECODE);
  JS_FreeValue(compile_ctx, compiled);
  if (buf == NULL) {
    if (tmp_rt != NULL) {
      JSValue exc = JS_GetException(compile_ctx);
      const char *msg = JS_ToCString(compile_ctx, exc);
      JS_ThrowInternalError(
        ctx,
        "%s",
        msg != NULL ? msg : "bytecode serialization failed"
      );
      if (msg != NULL) {
        JS_FreeCString(compile_ctx, msg);
      }
      JS_FreeValue(compile_ctx, exc);
      JS_FreeContext(compile_ctx);
      JS_FreeRuntime(tmp_rt);
    }
    *out_len = -1;
    return moonbit_make_bytes_raw(0);
  }
  if (len > (size_t)INT32_MAX) {
    js_free(compile_ctx, buf);
    if (tmp_rt != NULL) {
      JS_FreeContext(compile_ctx);
      JS_FreeRuntime(tmp_rt);
    }
    JS_ThrowRangeError(ctx, "bytecode exceeds maximum MoonBit Bytes length");
    *out_len = -1;
    return moonbit_make_bytes_raw(0);
  }

  bytes = moonbit_make_bytes_raw((int32_t)len);
  if (len != 0) {
    memcpy(bytes, buf, len);
  }
  js_free(compile_ctx, buf);
  if (tmp_rt != NULL) {
    JS_FreeContext(compile_ctx);
    JS_FreeRuntime(tmp_rt);
  }
  *out_len = (int32_t)len;
  return bytes;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbit_quickjs_context_write_object_bytecode(
  moonbit_quickjs_context_t *context,
  moonbit_quickjs_value_t *value,
  int32_t *out_len
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  size_t len = 0;
  uint8_t *buf = JS_WriteObject(
    ctx,
    &len,
    moonbit_quickjs_require_value(value),
    JS_WRITE_OBJ_BYTECODE
  );
  moonbit_bytes_t bytes;

  if (buf == NULL) {
    *out_len = -1;
    return moonbit_make_bytes_raw(0);
  }
  if (len > (size_t)INT32_MAX) {
    js_free(ctx, buf);
    JS_ThrowRangeError(ctx, "bytecode exceeds maximum MoonBit Bytes length");
    *out_len = -1;
    return moonbit_make_bytes_raw(0);
  }
  bytes = moonbit_make_bytes_raw((int32_t)len);
  if (len != 0) {
    memcpy(bytes, buf, len);
  }
  js_free(ctx, buf);
  *out_len = (int32_t)len;
  return bytes;
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *
moonbit_quickjs_context_read_object_bytecode(
  moonbit_quickjs_context_t *context,
  moonbit_bytes_t bytecode,
  int32_t bytecode_len,
  int32_t rom_data
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  int flags = JS_READ_OBJ_BYTECODE;
  int pinned = 0;
  JSValue value;

  if (bytecode == NULL || bytecode_len <= 0) {
    JS_ThrowSyntaxError(ctx, "empty bytecode buffer");
    return moonbit_quickjs_make_value(JS_EXCEPTION, context->runtime_owner);
  }
  if (rom_data != 0) {
    if (moonbit_quickjs_runtime_pin_rom_buffer(
          context->runtime_owner,
          bytecode
        ) < 0) {
      JS_ThrowOutOfMemory(ctx);
      return moonbit_quickjs_make_value(JS_EXCEPTION, context->runtime_owner);
    }
    pinned = 1;
    flags |= JS_READ_OBJ_ROM_DATA;
  }
  value = JS_ReadObject(
    ctx,
    (const uint8_t *)bytecode,
    (size_t)bytecode_len,
    flags
  );
  if (JS_IsException(value) && pinned &&
      context->runtime_owner->rom_buffer_count > 0) {
    moonbit_decref(
      context->runtime_owner->rom_buffers
        [--context->runtime_owner->rom_buffer_count]
    );
  }
  return moonbit_quickjs_make_value(value, context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_eval_function(
  moonbit_quickjs_context_t *context,
  moonbit_quickjs_value_t *func_obj
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  JSValueConst raw = moonbit_quickjs_require_value(func_obj);
  JSValue value;

  if (JS_VALUE_GET_TAG(raw) == JS_TAG_MODULE) {
    if (JS_ResolveModule(ctx, raw) < 0) {
      return moonbit_quickjs_make_value(JS_EXCEPTION, context->runtime_owner);
    }
    if (moonbit_quickjs_set_import_meta(ctx, raw, 1) < 0) {
      return moonbit_quickjs_make_value(JS_EXCEPTION, context->runtime_owner);
    }
  }
  /* JS_EvalFunction consumes its argument, so duplicate first to keep the
   * caller's MoonBit Value handle valid (e.g., for module_namespace()). */
  value = JS_EvalFunction(ctx, JS_DupValue(ctx, raw));
  return moonbit_quickjs_make_value(value, context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *
moonbit_quickjs_context_module_namespace(
  moonbit_quickjs_context_t *context,
  moonbit_quickjs_value_t *module_value
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  JSValueConst raw = moonbit_quickjs_require_value(module_value);
  JSModuleDef *module;

  if (JS_VALUE_GET_TAG(raw) != JS_TAG_MODULE) {
    JS_ThrowTypeError(ctx, "value is not an ES module");
    return moonbit_quickjs_make_value(JS_EXCEPTION, context->runtime_owner);
  }
  module = (JSModuleDef *)JS_VALUE_GET_PTR(raw);
  return moonbit_quickjs_make_value(
    JS_GetModuleNamespace(ctx, module),
    context->runtime_owner
  );
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *
moonbit_quickjs_context_new_array_buffer(
  moonbit_quickjs_context_t *context,
  const uint8_t *data,
  int32_t data_len
) {
  static const uint8_t empty = 0;
  JSContext *ctx = moonbit_quickjs_require_context(context);
  size_t len = data_len > 0 ? (size_t)data_len : 0;
  const uint8_t *src = len > 0 && data != NULL ? data : &empty;
  JSValue ab = JS_NewArrayBufferCopy(ctx, src, len);
  return moonbit_quickjs_make_value(ab, context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *
moonbit_quickjs_context_new_uint8_array(
  moonbit_quickjs_context_t *context,
  const uint8_t *data,
  int32_t data_len
) {
  static const uint8_t empty = 0;
  JSContext *ctx = moonbit_quickjs_require_context(context);
  size_t len = data_len > 0 ? (size_t)data_len : 0;
  const uint8_t *src = len > 0 && data != NULL ? data : &empty;
  JSValue ab = JS_NewArrayBufferCopy(ctx, src, len);
  JSValue u8;

  if (JS_IsException(ab)) {
    return moonbit_quickjs_make_value(ab, context->runtime_owner);
  }
  {
    /* js_typed_array_constructor reads argv[1] (offset) and argv[2] (length)
     * unconditionally when argv[0] is an ArrayBuffer, so pass all 3 slots. */
    JSValue args[3] = { ab, JS_UNDEFINED, JS_UNDEFINED };
    u8 = JS_NewTypedArray(ctx, 3, args, JS_TYPED_ARRAY_UINT8);
  }
  JS_FreeValue(ctx, ab);
  return moonbit_quickjs_make_value(u8, context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *
moonbit_quickjs_context_new_promise_capability(
  moonbit_quickjs_context_t *context
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  JSValue resolving_funcs[2];
  JSValue promise;
  JSValue tuple;

  resolving_funcs[0] = JS_UNDEFINED;
  resolving_funcs[1] = JS_UNDEFINED;
  promise = JS_NewPromiseCapability(ctx, resolving_funcs);
  if (JS_IsException(promise)) {
    return moonbit_quickjs_make_value(promise, context->runtime_owner);
  }
  tuple = JS_NewArray(ctx);
  if (JS_IsException(tuple)) {
    JS_FreeValue(ctx, promise);
    JS_FreeValue(ctx, resolving_funcs[0]);
    JS_FreeValue(ctx, resolving_funcs[1]);
    return moonbit_quickjs_make_value(tuple, context->runtime_owner);
  }
  if (JS_SetPropertyUint32(ctx, tuple, 0, promise) < 0) {
    JS_FreeValue(ctx, resolving_funcs[0]);
    JS_FreeValue(ctx, resolving_funcs[1]);
    JS_FreeValue(ctx, tuple);
    return moonbit_quickjs_make_value(JS_EXCEPTION, context->runtime_owner);
  }
  if (JS_SetPropertyUint32(ctx, tuple, 1, resolving_funcs[0]) < 0) {
    JS_FreeValue(ctx, resolving_funcs[1]);
    JS_FreeValue(ctx, tuple);
    return moonbit_quickjs_make_value(JS_EXCEPTION, context->runtime_owner);
  }
  if (JS_SetPropertyUint32(ctx, tuple, 2, resolving_funcs[1]) < 0) {
    JS_FreeValue(ctx, tuple);
    return moonbit_quickjs_make_value(JS_EXCEPTION, context->runtime_owner);
  }
  return moonbit_quickjs_make_value(tuple, context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_new_error(
  moonbit_quickjs_context_t *context,
  const char *message,
  int32_t message_len
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  JSValue err = JS_NewError(ctx);
  JSValue msg;

  if (JS_IsException(err)) {
    return moonbit_quickjs_make_value(err, context->runtime_owner);
  }
  msg = JS_NewStringLen(
    ctx,
    message != NULL ? message : "",
    message_len > 0 ? (size_t)message_len : 0
  );
  if (JS_IsException(msg)) {
    JS_FreeValue(ctx, err);
    return moonbit_quickjs_make_value(msg, context->runtime_owner);
  }
  if (JS_DefinePropertyValueStr(
        ctx,
        err,
        "message",
        msg,
        JS_PROP_WRITABLE | JS_PROP_CONFIGURABLE
      ) < 0) {
    JS_FreeValue(ctx, err);
    return moonbit_quickjs_make_value(JS_EXCEPTION, context->runtime_owner);
  }
  return moonbit_quickjs_make_value(err, context->runtime_owner);
}

MOONBIT_FFI_EXPORT moonbit_quickjs_value_t *moonbit_quickjs_context_throw_error(
  moonbit_quickjs_context_t *context,
  const char *message,
  int32_t message_len
) {
  JSContext *ctx = moonbit_quickjs_require_context(context);
  JSValue err = JS_NewError(ctx);
  JSValue msg;

  if (JS_IsException(err)) {
    return moonbit_quickjs_make_value(err, context->runtime_owner);
  }
  msg = JS_NewStringLen(
    ctx,
    message != NULL ? message : "",
    message_len > 0 ? (size_t)message_len : 0
  );
  if (JS_IsException(msg)) {
    JS_FreeValue(ctx, err);
    return moonbit_quickjs_make_value(msg, context->runtime_owner);
  }
  if (JS_DefinePropertyValueStr(
        ctx,
        err,
        "message",
        msg,
        JS_PROP_WRITABLE | JS_PROP_CONFIGURABLE
      ) < 0) {
    JS_FreeValue(ctx, err);
    return moonbit_quickjs_make_value(JS_EXCEPTION, context->runtime_owner);
  }
  return moonbit_quickjs_make_value(
    JS_Throw(ctx, err),
    context->runtime_owner
  );
}
