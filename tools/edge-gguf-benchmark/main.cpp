#include "llama.h"
#include "nlohmann/json.hpp"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <fstream>
#include <iostream>
#include <memory>
#include <sstream>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>
#include <sys/resource.h>
#include <sys/stat.h>

using json = nlohmann::ordered_json;
using Clock = std::chrono::steady_clock;
static double milliseconds(Clock::time_point start) {
    return std::chrono::duration<double, std::milli>(Clock::now() - start).count();
}

struct MemorySampler {
    std::atomic<bool> stopped{false};
    long maxPssKb = 0, maxSwapPssKb = 0, maxRssKb = 0;
    int samples = 0;
    std::thread thread;
    MemorySampler() : thread([this] {
        do {
            sample();
            std::this_thread::sleep_for(std::chrono::milliseconds(50));
        } while (!stopped.load());
    }) {}
    void sample() {
        std::ifstream input("/proc/self/smaps_rollup");
        if (!input.is_open()) { input.open("/proc/self/smaps"); }
        if (!input.is_open()) { return; }
        long pss = 0, swap = 0, rss = 0;
        std::string line;
        while (std::getline(input, line)) {
            std::istringstream fields(line);
            std::string key;
            long value = 0;
            fields >> key >> value;
            if (key == "Pss:") pss += value;
            if (key == "SwapPss:") swap += value;
            if (key == "Rss:") rss += value;
        }
        if (rss > 0) {
            maxPssKb = std::max(maxPssKb, pss + swap);
            maxSwapPssKb = std::max(maxSwapPssKb, swap);
            maxRssKb = std::max(maxRssKb, rss);
            samples++;
        }
    }
    void stop() {
        stopped.store(true);
        if (thread.joinable()) thread.join();
    }
    ~MemorySampler() { stop(); }
};

struct Deadline {
    Clock::time_point started;
    int timeoutMs;
    const std::atomic<bool> & cancellation;
    bool cancelled() const { return cancellation.load(); }
    bool expired() const { return milliseconds(started) >= timeoutMs; }
    bool abort() const { return cancelled() || expired(); }
    static bool callback(void * data) { return static_cast<Deadline *>(data)->abort(); }
    static bool progress(float, void * data) { return !callback(data); }
    void check() const {
        if (cancelled()) throw std::runtime_error("cancelled");
        if (expired()) throw std::runtime_error("timeout");
    }
};

struct Backend {
    Backend() { llama_backend_init(); }
    ~Backend() { llama_backend_free(); }
};

static void appendTokens(std::vector<llama_token> & result, const llama_vocab * vocab,
                         const std::string & text, bool controls) {
    int size = -llama_tokenize(vocab, text.data(), static_cast<int>(text.size()), nullptr, 0, false, controls);
    if (size == 0) return;
    if (size < 0) throw std::runtime_error("invalid tokenizer size");
    std::vector<llama_token> tokens(size);
    int written = llama_tokenize(vocab, text.data(), static_cast<int>(text.size()), tokens.data(), size, false, controls);
    if (written != size) throw std::runtime_error("tokenization failed");
    result.insert(result.end(), tokens.begin(), tokens.end());
}

static json run(const std::string & modelPath, const json & request, const std::atomic<bool> & cancellation,
                std::atomic<int> & phase) {
    const auto started = Clock::now();
    const int capacity = request.value("capacity", 1024);
    const int budget = request.value("maxNewTokens", 24);
    const int threads = request.value("threads", 2);
    const int timeoutMs = request.value("timeoutMilliseconds", 60000);
    if (capacity < 128 || capacity > 4096 || budget < 1 || budget > 512 ||
        threads < 1 || threads > 8 || timeoutMs < 1 || timeoutMs > 300000) {
        throw std::runtime_error("invalid benchmark budget");
    }
    Deadline deadline{started, timeoutMs, cancellation};
    deadline.check();
    MemorySampler memory;
    Backend backend;
    auto modelParams = llama_model_default_params();
    modelParams.n_gpu_layers = 0;
    modelParams.load_mode = LLAMA_LOAD_MODE_MMAP;
    modelParams.progress_callback = Deadline::progress;
    modelParams.progress_callback_user_data = &deadline;
    std::unique_ptr<llama_model, decltype(&llama_model_free)> model(
        llama_model_load_from_file(modelPath.c_str(), modelParams), llama_model_free);
    deadline.check();
    if (!model) throw std::runtime_error("GGUF model load failed");
    const auto vocab = llama_model_get_vocab(model.get());
    const double modelLoadMs = milliseconds(started);
    phase.store(2);
    const auto tokenizeStarted = Clock::now();
    std::vector<llama_token> input;
    // Parse control tokens only in program-owned literals; source prose stays ordinary text.
    appendTokens(input, vocab, "<|im_start|>system\n", true);
    appendTokens(input, vocab, request.at("system").get<std::string>(), false);
    appendTokens(input, vocab, "<|im_end|>\n<|im_start|>user\n", true);
    appendTokens(input, vocab, request.at("text").get<std::string>(), false);
    appendTokens(input, vocab, "<|im_end|>\n<|im_start|>assistant\n", true);
    if (request.contains("tokenizerCases")) {
        std::vector<std::vector<llama_token>> ids;
        for (const auto & item : request.at("tokenizerCases")) {
            deadline.check();
            std::vector<llama_token> encoded;
            appendTokens(encoded, vocab, item.get<std::string>(), false);
            ids.push_back(std::move(encoded));
        }
        return {{"inputIds", input}, {"tokenizerIds", ids}};
    }
    if (input.empty() || input.size() + budget > static_cast<size_t>(capacity)) {
        throw std::runtime_error("context budget exceeded; no truncation");
    }
    const double tokenizeMs = milliseconds(tokenizeStarted);
    auto params = llama_context_default_params();
    params.n_ctx = capacity;
    params.n_batch = std::min(capacity, 256);
    params.n_ubatch = std::min(capacity, 128);
    params.n_threads = threads;
    params.n_threads_batch = threads;
    params.abort_callback = Deadline::callback;
    params.abort_callback_data = &deadline;
    const auto contextStarted = Clock::now();
    std::unique_ptr<llama_context, decltype(&llama_free)> context(
        llama_init_from_model(model.get(), params), llama_free);
    if (!context) throw std::runtime_error("GGUF context initialization failed");
    const double contextMs = milliseconds(contextStarted);
    std::unique_ptr<llama_sampler, decltype(&llama_sampler_free)> sampler(
        llama_sampler_init_greedy(), llama_sampler_free);
    const auto prefillStarted = Clock::now();
    phase.store(3);
    for (size_t offset = 0; offset < input.size(); offset += params.n_batch) {
        deadline.check();
        auto batch = llama_batch_get_one(input.data() + offset, std::min<size_t>(params.n_batch, input.size() - offset));
        const int code = llama_decode(context.get(), batch);
        deadline.check();
        if (code != 0) throw std::runtime_error("GGUF prefill failed");
    }
    const double prefillMs = milliseconds(prefillStarted);
    const auto decodeStarted = Clock::now();
    phase.store(4);
    std::string output;
    std::vector<llama_token> generated;
    std::string stopReason = "token_limit";
    while (generated.size() < static_cast<size_t>(budget)) {
        deadline.check();
        llama_token token = llama_sampler_sample(sampler.get(), context.get(), -1);
        if (llama_vocab_is_eog(vocab, token)) { stopReason = "eos"; break; }
        char piece[256];
        int size = llama_token_to_piece(vocab, token, piece, sizeof(piece), 0, false);
        if (size < 0) throw std::runtime_error("token piece exceeds benchmark buffer");
        output.append(piece, size);
        generated.push_back(token);
        if (generated.size() < static_cast<size_t>(budget)) {
            auto batch = llama_batch_get_one(&token, 1);
            const int code = llama_decode(context.get(), batch);
            deadline.check();
            if (code != 0) throw std::runtime_error("GGUF decode failed");
        }
    }
    const double decodeMs = milliseconds(decodeStarted);
    const double totalMs = milliseconds(started);
    memory.stop();
    rusage usage{};
    getrusage(RUSAGE_SELF, &usage);
    struct stat info{};
    if (stat(modelPath.c_str(), &info) != 0) throw std::runtime_error("model stat failed");
    return {{"backend", "llama.cpp OHOS CPU Q4_0 benchmark"}, {"sourceId", request.value("sourceId", "")},
        {"text", output}, {"inputTokens", input.size()}, {"outputTokens", generated.size()},
        {"inputIds", input}, {"generatedIds", generated}, {"cacheCapacity", llama_n_ctx(context.get())},
        {"threads", threads}, {"modelFileBytes", info.st_size}, {"modelParameters", llama_model_n_params(model.get())},
        {"stopReason", stopReason}, {"modelLoadMilliseconds", modelLoadMs}, {"tokenizerMilliseconds", tokenizeMs},
        {"contextMilliseconds", contextMs}, {"prefillMilliseconds", prefillMs}, {"decodeMilliseconds", decodeMs},
        {"totalMilliseconds", totalMs}, {"sampledMaxPssKb", memory.maxPssKb},
        {"sampledMaxSwapPssKb", memory.maxSwapPssKb}, {"sampledMaxRssKb", memory.maxRssKb},
        {"kernelMaxRssKb", usage.ru_maxrss}, {"memorySamples", memory.samples}, {"memoryIntervalMs", 50}};
}

std::string runGgufBenchmark(const std::string & modelPath, const std::string & requestText,
                             const std::atomic<bool> & cancellation, std::atomic<int> & phase) {
    const auto started = Clock::now();
    try {
        const json request = json::parse(requestText);
        return run(modelPath, request, cancellation, phase).dump();
    } catch (const std::exception & error) {
        return json({{"error", error.what()}, {"elapsedMilliseconds", milliseconds(started)}}).dump();
    }
}
