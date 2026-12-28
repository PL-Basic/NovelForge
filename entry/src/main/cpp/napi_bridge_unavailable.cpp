#include "napi/native_api.h"

static napi_value makeString(napi_env env, const char *text) {
    napi_value value;
    napi_create_string_utf8(env, text, NAPI_AUTO_LENGTH, &value);
    return value;
}

static napi_value benchmark(napi_env env, napi_callback_info info) {
    napi_value promise;
    napi_deferred deferred;
    if (napi_create_promise(env, &deferred, &promise) != napi_ok) {
        napi_throw_error(env, nullptr, "Cannot create GGUF availability promise");
        return nullptr;
    }
    napi_resolve_deferred(env, deferred,
        makeString(env, "{\"error\":\"端侧 GGUF 模型未配置；请提供匹配的 llama.cpp 源码后重新构建\"}"));
    return promise;
}

static napi_value cpuFeatures(napi_env env, napi_callback_info) {
    return makeString(env, "{\"dotprod\":false,\"fp16Vector\":false}");
}

static napi_value cancel(napi_env env, napi_callback_info) {
    napi_value value;
    napi_get_undefined(env, &value);
    return value;
}

static napi_value currentPhase(napi_env env, napi_callback_info) {
    return makeString(env, "idle");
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
extern "C" __attribute__((constructor)) void RegisterNovelForgeGgufUnavailable() {
    napi_module_register(&module);
}
