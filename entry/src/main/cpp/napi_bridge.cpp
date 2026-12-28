#include "napi/native_api.h"
#include <asm/hwcap.h>
#include <sys/auxv.h>
#include <atomic>
#include <memory>
#include <string>

std::string runGgufBenchmark(const std::string & modelPath, const std::string & requestText,
                            const std::atomic<bool> & cancellation, std::atomic<int> & phase);
static std::atomic<bool> occupied{false};
static std::atomic<bool> cancellation{false};
static std::atomic<int> phase{0};

struct Task {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::string path, request, result;
};

static bool readString(napi_env env, napi_value value, std::string & output) {
    napi_valuetype type;
    size_t size = 0;
    if (napi_typeof(env, value, &type) != napi_ok || type != napi_string ||
        napi_get_value_string_utf8(env, value, nullptr, 0, &size) != napi_ok || size > 65536) return false;
    std::string buffer(size + 1, '\0');
    if (napi_get_value_string_utf8(env, value, buffer.data(), buffer.size(), &size) != napi_ok) return false;
    buffer.resize(size);
    output = std::move(buffer);
    return true;
}

static napi_value benchmark(napi_env env, napi_callback_info info) {
    size_t count = 2;
    napi_value args[2];
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != 2) {
        napi_throw_type_error(env, nullptr, "Expected model path and request JSON"); return nullptr;
    }
    auto task = std::make_unique<Task>();
    if (!readString(env, args[0], task->path) || !readString(env, args[1], task->request) || task->path.empty()) {
        napi_throw_type_error(env, nullptr, "Invalid GGUF benchmark parameters"); return nullptr;
    }
    if (occupied.exchange(true)) {
        napi_throw_error(env, nullptr, "GGUF model task already running"); return nullptr;
    }
    cancellation.store(false);
    phase.store(1);
    napi_value promise, name;
    napi_create_string_utf8(env, "NovelForgeGgufBenchmark", NAPI_AUTO_LENGTH, &name);
    if (napi_create_promise(env, &task->deferred, &promise) != napi_ok) {
        phase.store(0); occupied.store(false); napi_throw_error(env, nullptr, "Cannot create benchmark promise"); return nullptr;
    }
    const napi_status created = napi_create_async_work(env, nullptr, name,
        [](napi_env, void * data) {
            auto task = static_cast<Task *>(data);
            task->result = runGgufBenchmark(task->path, task->request, cancellation, phase);
        },
        [](napi_env env, napi_status status, void * data) {
            std::unique_ptr<Task> task(static_cast<Task *>(data));
            napi_value value;
            const std::string result = status == napi_ok ? task->result : "{\"error\":\"native async task failed\"}";
            napi_create_string_utf8(env, result.data(), result.size(), &value);
            phase.store(0);
            occupied.store(false);
            napi_resolve_deferred(env, task->deferred, value);
            napi_delete_async_work(env, task->work);
        }, task.get(), &task->work);
    if (created != napi_ok || napi_queue_async_work(env, task->work) != napi_ok) {
        if (created == napi_ok) napi_delete_async_work(env, task->work);
        phase.store(0);
        occupied.store(false);
        napi_value message, error;
        napi_create_string_utf8(env, "Cannot queue GGUF benchmark", NAPI_AUTO_LENGTH, &message);
        napi_create_error(env, nullptr, message, &error);
        napi_reject_deferred(env, task->deferred, error);
        return promise;
    }
    task.release();
    return promise;
}

static napi_value cpuFeatures(napi_env env, napi_callback_info) {
    const unsigned long caps = getauxval(AT_HWCAP);
    const std::string text = std::string("{\"dotprod\":") + (caps & HWCAP_ASIMDDP ? "true" : "false") +
        ",\"fp16Vector\":" + (caps & HWCAP_ASIMDHP ? "true" : "false") + "}";
    napi_value value;
    napi_create_string_utf8(env, text.c_str(), text.size(), &value);
    return value;
}

static napi_value cancel(napi_env env, napi_callback_info) {
    cancellation.store(true);
    napi_value value;
    napi_get_undefined(env, &value);
    return value;
}

static napi_value currentPhase(napi_env env, napi_callback_info) {
    const char * names[] = {"idle", "loading", "tokenizing", "prefill", "decode"};
    napi_value value;
    napi_create_string_utf8(env, names[phase.load()], NAPI_AUTO_LENGTH, &value);
    return value;
}

static napi_value init(napi_env env, napi_value exports) {
    napi_property_descriptor properties[] = {
        {"benchmark", nullptr, benchmark, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"cpuFeatures", nullptr, cpuFeatures, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"cancel", nullptr, cancel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"currentPhase", nullptr, currentPhase, nullptr, nullptr, nullptr, napi_default, nullptr}
    };
    napi_define_properties(env, exports, 4, properties);
    return exports;
}
static napi_module module = {1, 0, nullptr, init, "novelforge_gguf", nullptr, {0}};
extern "C" __attribute__((constructor)) void RegisterNovelForgeGguf() { napi_module_register(&module); }
