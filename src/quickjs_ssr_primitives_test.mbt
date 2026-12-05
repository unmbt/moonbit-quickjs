///|
test "bytecode compile, serialize, and execute across separate runtimes" {
  // Compile in build-time runtime A
  let rt_build = @quickjs.Runtime::new()
  let ctx_build = rt_build.new_context()
  let bytecode = match ctx_build.compile("const x = 19; const y = 23; x + y;") {
    Ok(bytes) => bytes
    Err(err) => abort(err.message())
  }
  ctx_build.destroy()
  rt_build.destroy()
  assert_true(bytecode.length() > 0)

  // Execute in runtime B (copied bytecode)
  let rt_run = @quickjs.Runtime::new()
  defer rt_run.destroy()
  let ctx_run = rt_run.new_context()
  defer ctx_run.destroy()
  let result = match ctx_run.eval_bytecode(bytecode) {
    Ok(v) => v
    Err(err) => abort(err.message())
  }
  defer result.destroy()
  inspect(result.to_int32(ctx_run), content="42")

  // Execute in runtime C with JS_READ_OBJ_ROM_DATA enabled
  let rt_rom = @quickjs.Runtime::new()
  defer rt_rom.destroy()
  let ctx_rom = rt_rom.new_context()
  defer ctx_rom.destroy()
  let rom_result = match ctx_rom.eval_bytecode(bytecode, rom_data=true) {
    Ok(v) => v
    Err(err) => abort(err.message())
  }
  defer rom_result.destroy()
  inspect(rom_result.to_int32(ctx_rom), content="42")
}

///|
test "bytecode invalid or empty payload reports QuickJsError" {
  let runtime = @quickjs.Runtime::new()
  defer runtime.destroy()
  let context = runtime.new_context()
  defer context.destroy()

  match context.read_object_bytecode(b"") {
    Ok(v) => {
      v.destroy()
      abort("expected empty bytecode to fail")
    }
    Err(err) => assert_true(err.message().contains("empty"))
  }
  match context.read_object_bytecode(b"\xFF\x00\x01") {
    Ok(v) => {
      v.destroy()
      abort("expected corrupt bytecode to fail")
    }
    Err(err) => assert_true(err.message().length() > 0)
  }
}

///|
test "bytecode module loader resolves relative chunks, bare specifiers, and module namespace" {
  // Precompile four modules in a build-time Runtime (simulating ciallo-qjs-pack)
  let modules : Map[String, Bytes] = Map([])
  let rt_build = @quickjs.Runtime::new()
  let ctx_build = rt_build.new_context()
  let shared_bc = match
    ctx_build.compile(
      "export function wrap(s) { return '<main>' + s + '</main>'; }",
      filename="shared/format.mjs",
      is_module=true,
    ) {
    Ok(b) => b
    Err(err) => abort(err.message())
  }
  let chunk_bc = match
    ctx_build.compile(
      "import { wrap } from '../shared/format.mjs';\n" +
      "import env from 'virtual:env';\n" +
      "export const chunkUrl = import.meta.url;\n" +
      "export function render(name) { return wrap(env.prefix + ':' + name); }",
      filename="chunks/render.mjs",
      is_module=true,
    ) {
    Ok(b) => b
    Err(err) => abort(err.message())
  }
  let env_bc = match
    ctx_build.compile(
      "export default { prefix: 'ciallo' };",
      filename="virtual:env",
      is_module=true,
    ) {
    Ok(b) => b
    Err(err) => abort(err.message())
  }
  let entry_bc = match
    ctx_build.compile(
      "import { render, chunkUrl } from './chunks/render.mjs';\n" +
      "export const meta = chunkUrl;\n" +
      "export default { render };",
      filename="index.mjs",
      is_module=true,
    ) {
    Ok(b) => b
    Err(err) => abort(err.message())
  }
  ctx_build.destroy()
  rt_build.destroy()

  modules["shared/format.mjs"] = shared_bc
  modules["chunks/render.mjs"] = chunk_bc
  modules["virtual:env"] = env_bc
  modules["index.mjs"] = entry_bc

  // Load and run in a fresh Runtime with rom_data=true
  let runtime = @quickjs.Runtime::new()
  defer runtime.destroy()
  assert_true(
    runtime.set_bytecode_module_loader(
      fn(name) { modules.get(name) },
      rom_data=true,
    ),
  )
  let context = runtime.new_context()
  defer context.destroy()

  let entry_mod = match
    context.read_object_bytecode(modules["index.mjs"], rom_data=true) {
    Ok(m) => m
    Err(err) => abort(err.message())
  }
  defer entry_mod.destroy()

  let eval_promise = match context.eval_function(entry_mod) {
    Ok(v) => v
    Err(err) => abort(err.message())
  }
  defer eval_promise.destroy()
  while runtime.is_job_pending() {
    assert_true(runtime.execute_pending_job() >= 0)
  }
  assert_eq(
    eval_promise.promise_state(context),
    @quickjs.promise_state_fulfilled,
  )

  let ns = match context.module_namespace(entry_mod) {
    Ok(v) => v
    Err(err) => abort(err.message())
  }
  defer ns.destroy()

  let meta = ns.get_property(context, "meta")
  defer meta.destroy()
  inspect(meta.to_string_lossy(context), content="file:///chunks/render.mjs")

  let default_export = ns.get_property(context, "default")
  defer default_export.destroy()
  let render_fn = default_export.get_property(context, "render")
  defer render_fn.destroy()
  assert_true(render_fn.is_function(context))

  let arg = context.new_string("ssr")
  defer arg.destroy()
  let rendered = match render_fn.try_call(context, default_export, [arg]) {
    Ok(v) => v
    Err(err) => abort(err.message())
  }
  defer rendered.destroy()
  inspect(rendered.to_string_lossy(context), content="<main>ciallo:ssr</main>")
}

///|
test "wall-clock timeout interrupts infinite loop on single thread and resets cleanly" {
  let runtime = @quickjs.Runtime::new()
  defer runtime.destroy()
  let flag = @quickjs.InterruptFlag::new()
  runtime.set_interrupt(flag)

  let context = runtime.new_context()
  defer context.destroy()

  flag.set_timeout_ms(25UL)
  let stuck = context.eval("let i = 0; while (true) { i++; }")
  defer stuck.destroy()
  assert_true(stuck.is_exception())
  assert_true(flag.is_timed_out())
  assert_true(context.exception_message().contains("interrupted"))

  // Reset allows immediate reuse of the same runtime and context
  flag.reset()
  assert_false(flag.is_timed_out())
  flag.set_timeout_ms(2000UL)
  let ok = context.eval("6 * 7")
  defer ok.destroy()
  assert_false(ok.is_exception())
  assert_false(flag.is_timed_out())
  inspect(ok.to_int32(context), content="42")
  flag.clear_timeout()
}

///|
test "binary buffers round-trip ArrayBuffer, Uint8Array, subviews, empty and detached" {
  let runtime = @quickjs.Runtime::new()
  defer runtime.destroy()
  let context = runtime.new_context()
  defer context.destroy()

  let payload = b"\x00\x01\x02hello\xFE\xFF"

  let ab = context.new_array_buffer(payload)
  defer ab.destroy()
  assert_true(ab.is_array_buffer(context))
  assert_false(ab.is_typed_array(context))
  match ab.to_bytes(context) {
    Ok(bytes) => assert_eq(bytes, payload)
    Err(err) => abort(err.message())
  }

  let u8 = context.new_uint8_array(payload)
  defer u8.destroy()
  assert_true(u8.is_typed_array(context))
  assert_false(u8.is_array_buffer(context))
  match u8.to_bytes(context) {
    Ok(bytes) => assert_eq(bytes, payload)
    Err(err) => abort(err.message())
  }

  // Empty buffers must succeed with length 0
  let empty_ab = context.new_array_buffer(b"")
  defer empty_ab.destroy()
  assert_true(empty_ab.is_array_buffer(context))
  match empty_ab.to_bytes(context) {
    Ok(bytes) => assert_eq(bytes.length(), 0)
    Err(err) => abort(err.message())
  }

  let empty_u8 = context.new_uint8_array(b"")
  defer empty_u8.destroy()
  assert_true(empty_u8.is_typed_array(context))
  match empty_u8.to_bytes(context) {
    Ok(bytes) => assert_eq(bytes.length(), 0)
    Err(err) => abort(err.message())
  }

  // Subarray view must respect byteOffset and byteLength
  let sub = context.eval("new Uint8Array([10, 20, 30, 40, 50]).subarray(1, 4)")
  defer sub.destroy()
  match sub.to_bytes(context) {
    Ok(bytes) => assert_eq(bytes, b"\x14\x1E\x28")
    Err(err) => abort(err.message())
  }

  // Detached ArrayBuffer must report Err
  ab.detach_array_buffer(context)
  match ab.to_bytes(context) {
    Ok(_) => abort("expected detached ArrayBuffer to fail")
    Err(err) => assert_true(err.message().length() > 0)
  }

  // Non-buffer value must report Err
  let num = context.new_int32(123)
  defer num.destroy()
  assert_false(num.is_array_buffer(context))
  assert_false(num.is_typed_array(context))
  match num.to_bytes(context) {
    Ok(_) => abort("expected number.to_bytes to fail")
    Err(err) => assert_true(err.message().length() > 0)
  }
}

///|
test "Value::call supports >8 args, this binding, and error propagation" {
  let runtime = @quickjs.Runtime::new()
  defer runtime.destroy()
  let context = runtime.new_context()
  defer context.destroy()

  let obj = context.eval(
    "({ base: 100, sum(...xs) { return this.base + xs.reduce((a, b) => a + b, 0); }, boom() { throw new Error('kaboom'); } })",
  )
  defer obj.destroy()

  let sum_fn = obj.get_property(context, "sum")
  defer sum_fn.destroy()
  let args : Array[@quickjs.Value] = []
  for i = 1; i <= 10; i = i + 1 {
    args.push(context.new_int32(i))
  }
  defer (for a in args {
    a.destroy()
  })
  let res = match sum_fn.try_call(context, obj, args) {
    Ok(v) => v
    Err(err) => abort(err.message())
  }
  defer res.destroy()
  inspect(res.to_int32(context), content="155")

  let boom_fn = obj.get_property(context, "boom")
  defer boom_fn.destroy()
  match boom_fn.try_call(context, obj, []) {
    Ok(v) => {
      v.destroy()
      abort("expected boom to throw")
    }
    Err(err) => assert_true(err.message().contains("kaboom"))
  }

  let arr = context.eval("[1, 2, 3]")
  defer arr.destroy()
  assert_true(arr.is_array(context))
  assert_false(obj.is_array(context))
}

///|
test "Promise capability resolves and rejects with real JS Error instances" {
  let runtime = @quickjs.Runtime::new()
  defer runtime.destroy()
  let context = runtime.new_context()
  defer context.destroy()

  let (p1, resolve1, reject1) = match context.new_promise_capability() {
    Ok(t) => t
    Err(err) => abort(err.message())
  }
  defer p1.destroy()
  defer resolve1.destroy()
  defer reject1.destroy()
  assert_eq(p1.promise_state(context), @quickjs.promise_state_pending)

  let undef = context.undefined()
  defer undef.destroy()
  let ok_val = context.new_string("resolved-value")
  defer ok_val.destroy()
  let call_res = resolve1.call(context, undef, [ok_val])
  defer call_res.destroy()
  assert_false(call_res.is_exception())
  assert_eq(p1.promise_state(context), @quickjs.promise_state_fulfilled)
  let settled = p1.promise_result(context)
  defer settled.destroy()
  inspect(settled.to_string_lossy(context), content="resolved-value")

  // Reject with real JS Error and verify JS catch sees `instanceof Error`
  let (p2, resolve2, reject2) = match context.new_promise_capability() {
    Ok(t) => t
    Err(err) => abort(err.message())
  }
  defer p2.destroy()
  defer resolve2.destroy()
  defer reject2.destroy()

  let global = context.global_object()
  defer global.destroy()
  ignore(global.set_property(context, "pendingErr", p2))
  let check_promise = context.eval(
    "pendingErr.catch(e => (e instanceof Error) + ':' + e.message)",
  )
  defer check_promise.destroy()

  let js_err = context.new_error("upstream timeout")
  defer js_err.destroy()
  assert_true(js_err.is_error(context))
  let rej_res = reject2.call(context, undef, [js_err])
  defer rej_res.destroy()
  while runtime.is_job_pending() {
    assert_true(runtime.execute_pending_job() >= 0)
  }
  assert_eq(
    check_promise.promise_state(context),
    @quickjs.promise_state_fulfilled,
  )
  let msg = check_promise.promise_result(context)
  defer msg.destroy()
  inspect(msg.to_string_lossy(context), content="true:upstream timeout")
}

///|
test "Value-level host functions and end-to-end async WinterCG SSR fetch loop" {
  // Step 1: Precompile SSR entry module in build-time runtime
  let rt_build = @quickjs.Runtime::new()
  let ctx_build = rt_build.new_context()
  let src =
    #|export default {
    #|  async fetch(url, bodyBytes) {
    #|    const echoed = __ciallo.echoBytes(bodyBytes);
    #|    const apiBytes = await __ciallo.internalFetch('/api/greeting?from=' + url);
    #|    const out = new Uint8Array(echoed.length + 1 + apiBytes.length);
    #|    out.set(echoed, 0);
    #|    out[echoed.length] = 124; // '|'
    #|    out.set(apiBytes, echoed.length + 1);
    #|    return out;
    #|  }
    #|};
  let entry_bytecode = match
    ctx_build.compile(src, filename="ssr_entry.mjs", is_module=true) {
    Ok(bc) => bc
    Err(err) => abort(err.message())
  }
  ctx_build.destroy()
  rt_build.destroy()

  // Step 2: Boot worker runtime with binary host callbacks + async promise pump
  let runtime = @quickjs.Runtime::new()
  defer runtime.destroy()
  let context = runtime.new_context()
  defer context.destroy()

  let pending_fetches : Array[(String, @quickjs.Value, @quickjs.Value)] = []

  // Direct binary passthrough & returning borrowed arg
  assert_true(
    context.define_function("__ciallo.echoBytes", fn(_ctx, _this, args) {
      if args.length() < 1 {
        return Err("missing bytes argument")
      }
      Ok(args[0])
    }),
  )

  // Host async fetch returning a real pending Promise
  assert_true(
    context.define_function("__ciallo.internalFetch", fn(ctx, _this, args) {
      if args.length() < 1 {
        return Err("missing url")
      }
      let url = args[0].to_string_lossy(ctx)
      match ctx.new_promise_capability() {
        Ok((promise, resolve, reject)) => {
          pending_fetches.push((url, resolve, reject))
          Ok(promise)
        }
        Err(err) => Err(err.message())
      }
    }),
  )

  // Verify throwing from Value-level host function
  let fail_fn = context.new_function("failHost", fn(_ctx, _this, _args) {
    Err("host failure")
  })
  defer fail_fn.destroy()
  let global = context.global_object()
  defer global.destroy()
  ignore(global.set_property(context, "failHost", fail_fn))
  let caught = context.eval(
    "(() => { try { failHost(); return 'no'; } catch (e) { return e.message; } })()",
  )
  defer caught.destroy()
  inspect(caught.to_string_lossy(context), content="host failure")

  // Load and evaluate precompiled SSR module
  let ssr_mod = match
    context.read_object_bytecode(entry_bytecode, rom_data=true) {
    Ok(m) => m
    Err(err) => abort(err.message())
  }
  defer ssr_mod.destroy()
  let mod_eval = match context.eval_function(ssr_mod) {
    Ok(v) => v
    Err(err) => abort(err.message())
  }
  defer mod_eval.destroy()
  while runtime.is_job_pending() {
    assert_true(runtime.execute_pending_job() >= 0)
  }

  let ns = match context.module_namespace(ssr_mod) {
    Ok(v) => v
    Err(err) => abort(err.message())
  }
  defer ns.destroy()
  let default_export = ns.get_property(context, "default")
  defer default_export.destroy()
  let fetch_fn = default_export.get_property(context, "fetch")
  defer fetch_fn.destroy()

  // Invoke entry.fetch("/posts", b"REQ")
  let url_arg = context.new_string("/posts")
  defer url_arg.destroy()
  let body_arg = context.new_uint8_array(b"REQ")
  defer body_arg.destroy()
  let resp_promise = match
    fetch_fn.try_call(context, default_export, [url_arg, body_arg]) {
    Ok(v) => v
    Err(err) => abort(err.message())
  }
  defer resp_promise.destroy()
  assert_eq(resp_promise.promise_state(context), @quickjs.promise_state_pending)
  assert_eq(pending_fetches.length(), 1)

  // Satisfy pending internal fetch from MoonBit and pump microtask queue
  let (req_url, resolve, reject) = pending_fetches[0]
  defer resolve.destroy()
  defer reject.destroy()
  inspect(req_url, content="/api/greeting?from=/posts")

  let undef = context.undefined()
  defer undef.destroy()
  let api_payload = context.new_uint8_array(b"<h1>Hello SSR</h1>")
  defer api_payload.destroy()
  let r = resolve.call(context, undef, [api_payload])
  defer r.destroy()
  assert_false(r.is_exception())

  while runtime.is_job_pending() {
    assert_true(runtime.execute_pending_job() >= 0)
  }
  assert_eq(
    resp_promise.promise_state(context),
    @quickjs.promise_state_fulfilled,
  )

  let html_val = resp_promise.promise_result(context)
  defer html_val.destroy()
  match html_val.to_bytes(context) {
    Ok(bytes) => assert_eq(bytes, b"REQ|<h1>Hello SSR</h1>")
    Err(err) => abort(err.message())
  }
}
