#pragma once
#include <pthread.h>
#include <sched.h>
#include <errno.h>

// OHOS 未公开 pthread_setaffinity_np；ggml 只在当前工作线程设置亲和性。
// 使用已公开的 sched_setaffinity，失败时沿用 ggml 自身的错误处理。
static inline int novelforge_setaffinity(pthread_t thread, size_t size, const cpu_set_t * mask) {
    if (!pthread_equal(thread, pthread_self())) return ENOTSUP;
    return sched_setaffinity(0, size, mask) == 0 ? 0 : errno;
}
#define pthread_setaffinity_np novelforge_setaffinity
