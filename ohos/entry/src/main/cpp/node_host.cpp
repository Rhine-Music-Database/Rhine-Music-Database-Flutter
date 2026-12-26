#include <dlfcn.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <hilog/log.h>
#include <napi/native_api.h>

namespace {

struct StartArgs {
    char *buffer;
    char **argv;
    int argc;
};

bool g_started = false;

void *nodeThreadMain(void *raw) {
    auto *args = static_cast<StartArgs *>(raw);
    void *handle = dlopen("libnode.so.137", RTLD_NOW | RTLD_GLOBAL);
    if (handle == nullptr) {
        handle = dlopen("libnode.so", RTLD_NOW | RTLD_GLOBAL);
    }
    if (handle == nullptr) {
        OH_LOG_ERROR(LOG_APP, "[rhine-node] dlopen libnode.so failed: %{public}s", dlerror());
        delete[] args->argv;
        free(args->buffer);
        delete args;
        return nullptr;
    }
    using NodeStart = int (*)(int, char **);
    auto start = reinterpret_cast<NodeStart>(dlsym(handle, "_ZN4node5StartEiPPc"));
    if (start == nullptr) {
        OH_LOG_ERROR(LOG_APP, "[rhine-node] dlsym node::Start failed: %{public}s", dlerror());
        dlclose(handle);
        delete[] args->argv;
        free(args->buffer);
        delete args;
        return nullptr;
    }
    const int code = start(args->argc, args->argv);
    OH_LOG_ERROR(LOG_APP, "[rhine-node] node::Start returned %{public}d", code);
    delete[] args->argv;
    free(args->buffer);
    delete args;
    return nullptr;
}

napi_value StartNode(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value values[4]{};
    napi_get_cb_info(env, info, &argc, values, nullptr, nullptr);
    if (g_started || argc < 4) {
        napi_value started = nullptr;
        napi_get_boolean(env, g_started, &started);
        return started;
    }
    size_t lengths[4]{};
    auto readString = [&](size_t index, char *out, size_t capacity) -> bool {
        napi_get_value_string_utf8(env, values[index], out, capacity, &lengths[index]);
        return lengths[index] > 0 && lengths[index] < capacity;
    };
    char script[2048]{};
    char port[32]{};
    char token[128]{};
    char cwd[1024]{};
    if (!readString(0, script, sizeof(script)) || !readString(1, port, sizeof(port)) ||
        !readString(2, token, sizeof(token)) || !readString(3, cwd, sizeof(cwd))) {
        napi_value result = nullptr;
        napi_get_boolean(env, false, &result);
        return result;
    }
    const size_t length = strlen("node") + 1 + strlen(script) + 1 + strlen(port) + 1 +
                          strlen(token) + 1;
    char *buffer = static_cast<char *>(calloc(length + 1, 1));
    if (buffer == nullptr) {
        napi_value result = nullptr;
        napi_get_boolean(env, false, &result);
        return result;
    }
    char **argv = new char *[4];
    const char *parts[4] = {"node", script, port, token};
    size_t offset = 0;
    for (int index = 0; index < 4; ++index) {
        const size_t partLength = strlen(parts[index]);
        memcpy(buffer + offset, parts[index], partLength);
        argv[index] = buffer + offset;
        offset += partLength + 1;
    }
    if (chdir(cwd) != 0) {
        OH_LOG_WARN(LOG_APP, "[rhine-node] chdir failed: %{public}s", cwd);
    }
    setenv("RHINE_NODE_IN_PROCESS", "1", 1);
    auto *args = new StartArgs{buffer, argv, 4};
    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    pthread_attr_setstacksize(&attributes, 8 * 1024 * 1024);
    pthread_t thread;
    const int created = pthread_create(&thread, &attributes, nodeThreadMain, args);
    pthread_attr_destroy(&attributes);
    if (created != 0) {
        delete[] argv;
        free(buffer);
        delete args;
        napi_value result = nullptr;
        napi_get_boolean(env, false, &result);
        return result;
    }
    pthread_detach(thread);
    g_started = true;
    napi_value result = nullptr;
    napi_get_boolean(env, true, &result);
    return result;
}

napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor descriptors[] = {
        {"startNode", nullptr, StartNode, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(descriptors) / sizeof(descriptors[0]),
                           descriptors);
    return exports;
}

napi_module module = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "rhine_node",
    .nm_priv = nullptr,
    .reserved = {0},
};

}  // namespace

extern "C" __attribute__((constructor)) void RegisterRhineNodeModule(void) {
    napi_module_register(&module);
}
