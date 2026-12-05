#include "stub_internal.h"

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>

static uint64_t moonbit_quickjs_monotonic_ms(void) {
  return (uint64_t)GetTickCount64();
}
#else
#include <time.h>

static uint64_t moonbit_quickjs_monotonic_ms(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0;
  }
  return (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)(ts.tv_nsec / 1000000L);
}
#endif

void moonbit_quickjs_clear_callback_loaders(
  moonbit_quickjs_runtime_t *runtime
) {
  if (runtime == NULL) {
    return;
  }
  if (runtime->module_handler != NULL) {
    moonbit_decref(runtime->module_handler);
    runtime->module_handler = NULL;
  }
  runtime->module_dispatch = NULL;
  if (runtime->bytecode_module_handler != NULL) {
    moonbit_decref(runtime->bytecode_module_handler);
    runtime->bytecode_module_handler = NULL;
  }
  runtime->bytecode_module_dispatch = NULL;
  runtime->bytecode_module_rom_data = 0;
}

int32_t moonbit_quickjs_runtime_pin_rom_buffer(
  moonbit_quickjs_runtime_t *runtime,
  moonbit_bytes_t bytes
) {
  if (runtime == NULL || bytes == NULL) {
    return -1;
  }
  if (runtime->rom_buffer_count == runtime->rom_buffer_capacity) {
    int32_t next_cap = runtime->rom_buffer_capacity == 0
      ? 8
      : runtime->rom_buffer_capacity * 2;
    moonbit_bytes_t *grown = realloc(
      runtime->rom_buffers,
      (size_t)next_cap * sizeof(moonbit_bytes_t)
    );
    if (grown == NULL) {
      return -1;
    }
    runtime->rom_buffers = grown;
    runtime->rom_buffer_capacity = next_cap;
  }
  moonbit_incref(bytes);
  runtime->rom_buffers[runtime->rom_buffer_count++] = bytes;
  return 0;
}

void moonbit_quickjs_runtime_finalize(void *self) {
  moonbit_quickjs_runtime_t *runtime = self;
  int32_t index;

  if (runtime == NULL || runtime->magic != MOONBIT_QUICKJS_RUNTIME_MAGIC) {
    return;
  }
  if (runtime->runtime != NULL) {
    JS_FreeRuntime(runtime->runtime);
    runtime->runtime = NULL;
  }
  for (index = 0; index < runtime->rom_buffer_count; index++) {
    if (runtime->rom_buffers[index] != NULL) {
      moonbit_decref(runtime->rom_buffers[index]);
    }
  }
  free(runtime->rom_buffers);
  runtime->rom_buffers = NULL;
  runtime->rom_buffer_count = 0;
  runtime->rom_buffer_capacity = 0;

  if (runtime->interrupt_flag != NULL) {
    moonbit_decref(runtime->interrupt_flag);
    runtime->interrupt_flag = NULL;
  }
  if (runtime->last_job_context != NULL) {
    moonbit_decref(runtime->last_job_context);
    runtime->last_job_context = NULL;
  }
  moonbit_quickjs_clear_callback_loaders(runtime);
  if (runtime->module_base_dir != NULL) {
    free(runtime->module_base_dir);
    runtime->module_base_dir = NULL;
  }
  runtime->magic = 0;
}

static void moonbit_quickjs_interrupt_flag_finalize(void *self) {
  moonbit_quickjs_interrupt_flag_t *flag = self;

  if (flag == NULL || flag->magic != MOONBIT_QUICKJS_FLAG_MAGIC) {
    return;
  }
  flag->magic = 0;
  flag->flag = 0;
  flag->deadline_ms = 0;
  flag->timed_out = 0;
}

static int moonbit_quickjs_interrupt_cb(JSRuntime *rt, void *opaque) {
  moonbit_quickjs_interrupt_flag_t *flag = opaque;

  (void)rt;
  if (flag == NULL || flag->magic != MOONBIT_QUICKJS_FLAG_MAGIC) {
    return 0;
  }
  if (flag->flag != 0) {
    return 1;
  }
  if (flag->deadline_ms != 0 &&
      moonbit_quickjs_monotonic_ms() >= flag->deadline_ms) {
    flag->timed_out = 1;
    return 1;
  }
  return 0;
}

moonbit_quickjs_runtime_t *moonbit_quickjs_make_runtime(JSRuntime *runtime) {
  moonbit_quickjs_runtime_t *wrapped;

  if (runtime == NULL) {
    abort();
  }

  wrapped = moonbit_make_external_object(
    moonbit_quickjs_runtime_finalize,
    sizeof(moonbit_quickjs_runtime_t)
  );
  wrapped->magic = MOONBIT_QUICKJS_RUNTIME_MAGIC;
  wrapped->runtime = runtime;
  wrapped->interrupt_flag = NULL;
  wrapped->last_job_status = 0;
  wrapped->last_job_context = NULL;
  wrapped->module_dispatch = NULL;
  wrapped->module_handler = NULL;
  wrapped->bytecode_module_dispatch = NULL;
  wrapped->bytecode_module_handler = NULL;
  wrapped->bytecode_module_rom_data = 0;
  wrapped->module_base_dir = NULL;
  wrapped->rom_buffers = NULL;
  wrapped->rom_buffer_count = 0;
  wrapped->rom_buffer_capacity = 0;
  return wrapped;
}

MOONBIT_FFI_EXPORT moonbit_quickjs_interrupt_flag_t *
moonbit_quickjs_interrupt_flag_new(void) {
  moonbit_quickjs_interrupt_flag_t *flag = moonbit_make_external_object(
    moonbit_quickjs_interrupt_flag_finalize,
    sizeof(moonbit_quickjs_interrupt_flag_t)
  );
  flag->magic = MOONBIT_QUICKJS_FLAG_MAGIC;
  flag->flag = 0;
  flag->deadline_ms = 0;
  flag->timed_out = 0;
  return flag;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_interrupt_flag_set(
  moonbit_quickjs_interrupt_flag_t *flag,
  int32_t value
) {
  if (flag == NULL || flag->magic != MOONBIT_QUICKJS_FLAG_MAGIC) {
    moonbit_quickjs_diagnose_stale("InterruptFlag");
  }
  flag->flag = value;
  return 0;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_interrupt_flag_set_timeout_ms(
  moonbit_quickjs_interrupt_flag_t *flag,
  uint64_t timeout_ms
) {
  if (flag == NULL || flag->magic != MOONBIT_QUICKJS_FLAG_MAGIC) {
    moonbit_quickjs_diagnose_stale("InterruptFlag");
  }
  flag->timed_out = 0;
  if (timeout_ms == 0) {
    flag->deadline_ms = 0;
  } else {
    uint64_t now = moonbit_quickjs_monotonic_ms();
    uint64_t deadline = now + timeout_ms;
    /* Guard against wrap-around and ensure non-zero sentinel. */
    if (deadline < now || deadline == 0) {
      deadline = UINT64_MAX;
    }
    flag->deadline_ms = deadline;
  }
  return 0;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_interrupt_flag_clear_timeout(
  moonbit_quickjs_interrupt_flag_t *flag
) {
  if (flag == NULL || flag->magic != MOONBIT_QUICKJS_FLAG_MAGIC) {
    moonbit_quickjs_diagnose_stale("InterruptFlag");
  }
  flag->deadline_ms = 0;
  flag->timed_out = 0;
  return 0;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_interrupt_flag_is_timed_out(
  moonbit_quickjs_interrupt_flag_t *flag
) {
  if (flag == NULL || flag->magic != MOONBIT_QUICKJS_FLAG_MAGIC) {
    moonbit_quickjs_diagnose_stale("InterruptFlag");
  }
  return flag->timed_out != 0;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_interrupt_flag_reset(
  moonbit_quickjs_interrupt_flag_t *flag
) {
  if (flag == NULL || flag->magic != MOONBIT_QUICKJS_FLAG_MAGIC) {
    moonbit_quickjs_diagnose_stale("InterruptFlag");
  }
  flag->flag = 0;
  flag->deadline_ms = 0;
  flag->timed_out = 0;
  return 0;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_runtime_set_interrupt(
  moonbit_quickjs_runtime_t *runtime,
  moonbit_quickjs_interrupt_flag_t *flag
) {
  JSRuntime *rt = moonbit_quickjs_require_runtime(runtime);

  if (flag != NULL && flag->magic != MOONBIT_QUICKJS_FLAG_MAGIC) {
    moonbit_quickjs_diagnose_stale("InterruptFlag");
  }
  JS_SetInterruptHandler(rt, moonbit_quickjs_interrupt_cb, flag);
  if (flag != NULL) {
    moonbit_incref(flag);
  }
  if (runtime->interrupt_flag != NULL) {
    moonbit_decref(runtime->interrupt_flag);
  }
  runtime->interrupt_flag = flag;
  return 0;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_runtime_clear_interrupt(
  moonbit_quickjs_runtime_t *runtime
) {
  JSRuntime *rt = moonbit_quickjs_require_runtime(runtime);

  JS_SetInterruptHandler(rt, NULL, NULL);
  if (runtime->interrupt_flag != NULL) {
    moonbit_decref(runtime->interrupt_flag);
    runtime->interrupt_flag = NULL;
  }
  return 0;
}

MOONBIT_FFI_EXPORT moonbit_quickjs_runtime_t *moonbit_quickjs_runtime_new(void) {
  return moonbit_quickjs_make_runtime(JS_NewRuntime());
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_runtime_destroy(
  moonbit_quickjs_runtime_t *runtime
) {
  moonbit_quickjs_runtime_finalize(runtime);
  return 0;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_runtime_set_info(
  moonbit_quickjs_runtime_t *runtime,
  const char *info
) {
  JS_SetRuntimeInfo(moonbit_quickjs_require_runtime(runtime), info);
  return 0;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_runtime_set_memory_limit(
  moonbit_quickjs_runtime_t *runtime,
  uint64_t limit
) {
  JS_SetMemoryLimit(moonbit_quickjs_require_runtime(runtime), (size_t)limit);
  return 0;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_runtime_set_gc_threshold(
  moonbit_quickjs_runtime_t *runtime,
  uint64_t threshold
) {
  JS_SetGCThreshold(moonbit_quickjs_require_runtime(runtime), (size_t)threshold);
  return 0;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_runtime_set_max_stack_size(
  moonbit_quickjs_runtime_t *runtime,
  uint64_t stack_size
) {
  JS_SetMaxStackSize(moonbit_quickjs_require_runtime(runtime), (size_t)stack_size);
  return 0;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_runtime_update_stack_top(
  moonbit_quickjs_runtime_t *runtime
) {
  JS_UpdateStackTop(moonbit_quickjs_require_runtime(runtime));
  return 0;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_runtime_set_can_block(
  moonbit_quickjs_runtime_t *runtime,
  int32_t can_block
) {
  JS_SetCanBlock(moonbit_quickjs_require_runtime(runtime), can_block);
  return 0;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_runtime_run_gc(
  moonbit_quickjs_runtime_t *runtime
) {
  JS_RunGC(moonbit_quickjs_require_runtime(runtime));
  return 0;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_runtime_is_job_pending(
  moonbit_quickjs_runtime_t *runtime
) {
  return JS_IsJobPending(moonbit_quickjs_require_runtime(runtime));
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_runtime_execute_pending_job(
  moonbit_quickjs_runtime_t *runtime
) {
  return JS_ExecutePendingJob(moonbit_quickjs_require_runtime(runtime), NULL);
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_runtime_execute_pending_job_ex(
  moonbit_quickjs_runtime_t *runtime
) {
  JSContext *ctx = NULL;
  JSRuntime *rt = moonbit_quickjs_require_runtime(runtime);
  int32_t status = JS_ExecutePendingJob(rt, &ctx);

  if (runtime->last_job_context != NULL) {
    moonbit_decref(runtime->last_job_context);
    runtime->last_job_context = NULL;
  }
  runtime->last_job_status = status;
  if (status > 0 && ctx != NULL) {
    moonbit_quickjs_context_t *wrapper = JS_GetContextOpaque(ctx);
    if (wrapper != NULL && wrapper->magic == MOONBIT_QUICKJS_CONTEXT_MAGIC) {
      moonbit_incref(wrapper);
      runtime->last_job_context = wrapper;
    }
  }
  return status;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_runtime_has_job_context(
  moonbit_quickjs_runtime_t *runtime
) {
  return runtime->last_job_context != NULL;
}

MOONBIT_FFI_EXPORT moonbit_quickjs_context_t *
moonbit_quickjs_runtime_take_job_context(
  moonbit_quickjs_runtime_t *runtime
) {
  moonbit_quickjs_context_t *source = runtime->last_job_context;
  moonbit_quickjs_context_t *alias;

  if (source == NULL) {
    return NULL;
  }
  alias = moonbit_quickjs_make_context_alias(source);

  moonbit_decref(source);
  runtime->last_job_context = NULL;
  return alias;
}

MOONBIT_FFI_EXPORT int32_t moonbit_quickjs_runtime_last_job_status(
  moonbit_quickjs_runtime_t *runtime
) {
  return runtime->last_job_status;
}
