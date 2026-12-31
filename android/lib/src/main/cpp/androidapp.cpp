/* -*- Mode: C++; tab-width: 4; indent-tabs-mode: nil; c-basic-offset: 4; fill-column: 100 -*- */
/*
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */

#include <config.h>

#include <jni.h>
#include <android/log.h>

#include <algorithm>
#include <cerrno>
#include <atomic>
#include <chrono>
#include <future>
#include <cstdlib>
#include <cstdint>
#include <mutex>
#include <memory>
#include <thread>
#include <utility>
#include <vector>
#include <condition_variable>
#include <unordered_set>
#include <string>

#include <Poco/JSON/Parser.h>
#include <sstream>
#include <FakeSocket.hpp>
#include <Kit.hpp>
#include <Log.hpp>
#include <COOLWSD.hpp>
#include <Protocol.hpp>
#include <SetupKitEnvironment.hpp>
#include <Util.hpp>

#include <osl/detail/android-bootstrap.h>

#include <unistd.h>

const int SHOW_JS_MAXLEN = 70;

int coolwsd_server_socket_fd = -1;

const char* user_name;

namespace {
std::string javaStringToUtf8(JNIEnv* env, jstring value, bool& valid);

void rememberDocumentUserName(const std::string& name)
{
    // Storage copies this name when opening a document. Keep previous UTF-8
    // buffers alive as well, so an earlier session never retains a dangling pointer.
    static std::unordered_set<std::string> names;
    user_name = names.insert(name).first->c_str();
}
}

static std::string fileURL;
static int fakeClientFd = -1;
static int closeNotificationPipeForForwardingThread[2] = {-1, -1};
static JavaVM* javaVM = nullptr;
static bool lokInitialized = false;
static std::atomic<bool> g_coolwsdThreadRunning{false};
static std::mutex g_coolwsdStartMutex;
static std::atomic<bool> g_coolwsdReuseAwaitingHullO{false};
static std::atomic<int> g_coolwsdSessionGeneration{0};
static std::atomic<int> g_androidPendingKitActionGeneration{0};
static std::atomic<unsigned> g_mobileAppDocIdCounter{1};
static unsigned g_currentMobileAppDocId = 0;
static std::atomic<int> g_hulloConnectedSession{-1};
static std::atomic<bool> g_app2jsRunning{false};
static std::mutex g_serverListenMutex;
static std::condition_variable g_serverListenCv;
static std::mutex g_app2jsMutex;
static std::condition_variable g_app2jsCv;

// Remember the reference to the LOActivity
jclass g_loActivityClz = nullptr;
jobject g_loActivityObj = nullptr;
static bool g_javaCallbacksEnabled = false;

extern "C" JNIEXPORT jint JNICALL
JNI_OnLoad(JavaVM* vm, void*) {
    javaVM = vm;
    libreofficekit_set_javavm(vm);

    JNIEnv* env;
    if (vm->GetEnv((void**)&env, JNI_VERSION_1_6) != JNI_OK) {
        return JNI_ERR; // JNI version not supported.
    }


    // Uncomment the following to see the logs from the core too
    //setenv("SAL_LOG", "+WARN+INFO", 0);
#if ENABLE_DEBUG
    Log::initialize("Mobile", "debug", false, false, {}, false, {});
#else
    Log::initialize("Mobile", "information", false, false, {}, false, {});
#endif
    return JNI_VERSION_1_6;
}

// Exception safe JVM detach, JNIEnv is TLS for Java - so per-thread.
class JNIThreadContext
{
    JNIEnv *_env = nullptr;
    bool _attachedHere = false;
public:
    JNIThreadContext()
    {
        assert(javaVM != nullptr);
        jint res = javaVM->GetEnv((void**)&_env, JNI_VERSION_1_6);
        if (res == JNI_EDETACHED) {
            LOG_DBG("Attach worker thread");
            res = javaVM->AttachCurrentThread(&_env, nullptr);
            if (JNI_OK == res) {
                _attachedHere = true;
            } else {
                LOG_DBG("Failed to AttachCurrentThread");
                _env = nullptr;
            }
        }
        else if (res == JNI_EVERSION) {
            LOG_DBG("GetEnv version not supported");
            return;
        }
        else if (res != JNI_OK) {
            LOG_DBG("GetEnv another error " << res);
            return;
        }
    }

    ~JNIThreadContext()
    {
        if (_attachedHere && javaVM != nullptr)
            javaVM->DetachCurrentThread();
    }

    JNIEnv *getEnv() const { return _env; }
};

static void send2JS(const JNIThreadContext &jctx, const std::vector<char>& buffer)
{
    if (!buffer.empty())
    {
        const size_t probeLen = buffer.size() < 96 ? buffer.size() : 96;
        const std::string probe(buffer.data(), probeLen);
        if (probe.find("BYE") != std::string::npos || probe.find("close") != std::string::npos)
        {
            __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                                "exit_probe_send2JS msg=%.96s callbacks=%d pid=%d",
                                probe.c_str(), g_javaCallbacksEnabled ? 1 : 0, getpid());
        }
        if (probe.rfind("progress:", 0) == 0 || probe.rfind("error:", 0) == 0)
        {
            __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                                "wsd2js session=%d appDocId=%u msg=%.96s pid=%d",
                                g_coolwsdSessionGeneration.load(), g_currentMobileAppDocId,
                                probe.c_str(), getpid());
        }
    }
    if (!g_javaCallbacksEnabled || g_loActivityObj == nullptr || g_loActivityClz == nullptr) {
        return;
    }
    LOG_DBG("Send to JS: " << COOLProtocol::getAbbreviatedMessage(buffer.data(), buffer.size()));

    JNIEnv *env = jctx.getEnv();

    jbyteArray jmessage = env->NewByteArray(buffer.size());
    env->SetByteArrayRegion(jmessage, 0, buffer.size(),
                            reinterpret_cast<const jbyte *>(buffer.data()));

    jmethodID callFakeWebsocket = env->GetMethodID(g_loActivityClz, "rawCallFakeWebsocketOnMessage", "([B)V");
    env->CallVoidMethod(g_loActivityObj, callFakeWebsocket, jmessage);
    env->DeleteLocalRef(jmessage);

    if (env->ExceptionCheck())
        env->ExceptionDescribe();
}

void postDirectMessage(std::string message)
{
    const bool isBye = (message.rfind("BYE", 0) == 0);
    const bool isSaveMsg = (message.rfind("SAVE", 0) == 0);
    if (isBye || message.rfind("close", 0) == 0 || isSaveMsg)
    {
        __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                            "exit_probe_postDirectMessage msg=%.96s callbacks=%d hasObj=%d pid=%d",
                            message.c_str(), g_javaCallbacksEnabled ? 1 : 0,
                            g_loActivityObj != nullptr ? 1 : 0, getpid());
    }
    if (!g_javaCallbacksEnabled || g_loActivityObj == nullptr || g_loActivityClz == nullptr) {
        if (isBye || isSaveMsg)
        {
            __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                                "exit_probe_postDirectMessage_blocked reason=callbacks_disabled msg=%.32s pid=%d",
                                message.c_str(), getpid());
        }
        return;
    }
    JNIThreadContext ctx;
    JNIEnv *env = ctx.getEnv();

    jstring jstr = env->NewStringUTF(message.c_str());
    jmethodID callPostMobileMessage = env->GetMethodID(g_loActivityClz, "postMobileMessage", "(Ljava/lang/String;)V");
    env->CallVoidMethod(g_loActivityObj, callPostMobileMessage, jstr);
    env->DeleteLocalRef(jstr);

    if (env->ExceptionCheck())
        env->ExceptionDescribe();
}

/// Close the document session (disconnect client). Matches iOS/gtk/wasm: only close
/// the notification pipe; do NOT block on lokit_main_mutex / coolwsdRunningMutex —
/// that deadlocks or kills the process on Impress exit (log stops at closeDocument_start).
void closeDocument()
{
    __android_log_print(ANDROID_LOG_INFO, "LOActivity", "closeDocument_start pid=%d", getpid());
    if (closeNotificationPipeForForwardingThread[0] >= 0)
    {
        fakeSocketClose(closeNotificationPipeForForwardingThread[0]);
        closeNotificationPipeForForwardingThread[0] = -1;
    }
    __android_log_print(ANDROID_LOG_INFO, "LOActivity", "closeDocument_done pid=%d", getpid());
}

static void runCoolwsdThread()
{
    char* argv[2];
    argv[0] = strdup("mobile");
    argv[1] = nullptr;
    Util::setThreadName("app");
    __android_log_print(ANDROID_LOG_INFO, "LOActivity", "coolwsd_thread_start pid=%d", getpid());
    std::unique_ptr<COOLWSD> coolwsd = std::make_unique<COOLWSD>();
    coolwsd->run(1, argv);
    coolwsd_server_socket_fd = -1;
    {
        std::lock_guard<std::mutex> lock(g_serverListenMutex);
        g_serverListenCv.notify_all();
    }
    g_coolwsdThreadRunning.store(false);
    __android_log_print(ANDROID_LOG_ERROR, "LOActivity",
                        "coolwsd_run_unexpected_return pid=%d", getpid());
}

static void ensureCoolwsdThreadRunning()
{
    if (g_coolwsdThreadRunning.load())
        return;
    std::lock_guard<std::mutex> lock(g_coolwsdStartMutex);
    if (g_coolwsdThreadRunning.load())
        return;
    g_coolwsdThreadRunning.store(true);
    std::thread(runCoolwsdThread).detach();
}

static bool waitForServerListening(int timeoutMs)
{
    std::unique_lock<std::mutex> lock(g_serverListenMutex);
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeoutMs);
    while ((coolwsd_server_socket_fd < 0 || !g_coolwsdThreadRunning.load())
           && std::chrono::steady_clock::now() < deadline)
        g_serverListenCv.wait_until(lock, deadline);
    return coolwsd_server_socket_fd >= 0 && g_coolwsdThreadRunning.load();
}

/// fakeSocketConnect blocks until accept; run on a helper thread with a timeout.
static int fakeSocketConnectWithTimeout(int clientFd, int serverFd, int timeoutMs)
{
    std::atomic<int> result{-2};
    std::thread connectThread([clientFd, serverFd, &result] {
        result.store(fakeSocketConnect(clientFd, serverFd));
    });
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeoutMs);
    while (result.load() == -2 && std::chrono::steady_clock::now() < deadline)
        std::this_thread::sleep_for(std::chrono::milliseconds(20));
    if (result.load() == -2)
    {
        connectThread.detach();
        return -2;
    }
    connectThread.join();
    return result.load();
}

static bool waitForApp2jsIdleImpl(int timeoutMs)
{
    std::unique_lock<std::mutex> lock(g_app2jsMutex);
    return g_app2jsCv.wait_for(lock, std::chrono::milliseconds(timeoutMs),
                               [] { return !g_app2jsRunning.load(); });
}

static void markApp2jsStopped()
{
    g_app2jsRunning = false;
    g_app2jsCv.notify_all();
}

extern "C" void androidLogCoolwsdDiag(const char* phase, const char* detail)
{
    __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                        "coolwsd_diag phase=%s detail=%s pid=%d", phase, detail, getpid());
}

/// Legacy JNI hook; COOLWSD no longer restarts per document (iOS model).
extern "C" JNIEXPORT void JNICALL
Java_org_libreoffice_androidlib_LOActivity_setExpectCoolwsdRun(JNIEnv*, jobject, jboolean expect)
{
    __android_log_print(ANDROID_LOG_INFO, "LOActivity", "expect_coolwsd_run=%s (no-op ios_model)",
                        (expect == JNI_TRUE) ? "true" : "false");
}

/// Wait until app2js forwarding thread has exited after BYE.
extern "C" JNIEXPORT jboolean JNICALL
Java_org_libreoffice_androidlib_LOActivity_waitForApp2jsIdle(JNIEnv*, jobject, jint timeoutMs)
{
    const int ms = timeoutMs > 0 ? timeoutMs : 8000;
    const bool ok = waitForApp2jsIdleImpl(ms);
    __android_log_print(ANDROID_LOG_INFO, "LOActivity", "wait_app2js_idle=%s pid=%d",
                        ok ? "true" : "false", getpid());
    return ok ? JNI_TRUE : JNI_FALSE;
}

/// Kept for binary compat; maps to waitForApp2jsIdle under iOS model.
extern "C" JNIEXPORT jboolean JNICALL
Java_org_libreoffice_androidlib_LOActivity_waitForCoolwsdRunIdle(JNIEnv* env, jobject obj,
                                                                 jint timeoutMs)
{
    return Java_org_libreoffice_androidlib_LOActivity_waitForApp2jsIdle(env, obj, timeoutMs);
}

void androidNotifyCoolwsdServerListening()
{
    __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                        "coolwsd_server_listening fd=%d session=%d pid=%d",
                        coolwsd_server_socket_fd, g_coolwsdSessionGeneration.load(), getpid());
    g_serverListenCv.notify_all();
}

void androidNotifyCoolwsdServerStopped()
{
    coolwsd_server_socket_fd = -1;
    __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                        "coolwsd_server_stopped pid=%d", getpid());
    g_serverListenCv.notify_all();
}

/// Drop JNI callbacks to LOActivity after WebView is destroyed (avoid use-after-destroy crashes).
extern "C" JNIEXPORT void JNICALL
Java_org_libreoffice_androidlib_LOActivity_clearNativeActivityCallbacks(JNIEnv* env, jobject instance)
{
    // Android can destroy the previous Activity after its replacement has
    // registered callbacks. Only the current owner may detach the bridge.
    if (g_loActivityObj && !env->IsSameObject(instance, g_loActivityObj)) {
        __android_log_print(ANDROID_LOG_INFO, "LOActivity", "preserve_new_activity_callbacks");
        return;
    }
    g_javaCallbacksEnabled = false;
    if (g_loActivityObj != nullptr) {
        env->DeleteGlobalRef(g_loActivityObj);
        g_loActivityObj = nullptr;
    }
    __android_log_print(ANDROID_LOG_INFO, "LOActivity", "native_activity_callbacks_cleared pid=%d", getpid());
}

/// Handle a message from JavaScript.
extern "C" JNIEXPORT void JNICALL
Java_org_libreoffice_androidlib_LOActivity_postMobileMessageNative(JNIEnv *env, jobject, jstring message)
{
    const char *string_value = env->GetStringUTFChars(message, nullptr);

    if (string_value)
    {
        LOG_DBG("From JS: cool: " << string_value);

        if (strcmp(string_value, "HULLO") == 0)
        {
            const int session = g_coolwsdSessionGeneration.load();
            const bool isReuse = lokInitialized && g_coolwsdReuseAwaitingHullO.exchange(false);
            if (isReuse)
            {
                __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                                    "hullo_reuse_start clientFd=%d session=%d serverFd=%d pid=%d",
                                    fakeClientFd, session, coolwsd_server_socket_fd, getpid());
            }

            if (g_hulloConnectedSession.load() == session)
            {
                __android_log_print(ANDROID_LOG_WARN, "LOActivity",
                                    "hullo_ignore_duplicate session=%d pid=%d", session, getpid());
                env->ReleaseStringUTFChars(message, string_value);
                return;
            }

            if (!waitForServerListening(8000))
            {
                __android_log_print(ANDROID_LOG_WARN, "LOActivity",
                                    "hullo_wait_server_timeout session=%d clientFd=%d pid=%d",
                                    session, fakeClientFd, getpid());
                env->ReleaseStringUTFChars(message, string_value);
                return;
            }

            const int currentFakeClientFd = fakeClientFd;
            if (currentFakeClientFd < 0)
            {
                __android_log_print(ANDROID_LOG_WARN, "LOActivity",
                                    "hullo_invalid_client_fd session=%d pid=%d", session, getpid());
                env->ReleaseStringUTFChars(message, string_value);
                return;
            }

            const int rc = fakeSocketConnectWithTimeout(currentFakeClientFd, coolwsd_server_socket_fd, 8000);
            if (rc == -2)
            {
                __android_log_print(ANDROID_LOG_WARN, "LOActivity",
                                    "hullo_connect_timeout clientFd=%d serverFd=%d session=%d pid=%d",
                                    currentFakeClientFd, coolwsd_server_socket_fd, session, getpid());
                env->ReleaseStringUTFChars(message, string_value);
                return;
            }
            if (rc == -1)
            {
                __android_log_print(ANDROID_LOG_ERROR, "LOActivity",
                                    "hullo_connect_fail clientFd=%d serverFd=%d errno=%d session=%d pid=%d",
                                    currentFakeClientFd, coolwsd_server_socket_fd, errno, session,
                                    getpid());
                env->ReleaseStringUTFChars(message, string_value);
                return;
            }

            g_hulloConnectedSession.store(session);
            __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                                "hullo_connect_ok clientFd=%d serverFd=%d session=%d pid=%d",
                                currentFakeClientFd, coolwsd_server_socket_fd, session, getpid());

            closeNotificationPipeForForwardingThread[0] = -1;
            closeNotificationPipeForForwardingThread[1] = -1;
            fakeSocketPipe2(closeNotificationPipeForForwardingThread);

            g_app2jsRunning = true;
            std::thread([currentFakeClientFd]
                        {
                            Util::setThreadName("app2js");
                            JNIThreadContext ctx;
                            while (true)
                            {
                               struct pollfd pollfd[2];
                               pollfd[0].fd = currentFakeClientFd;
                               pollfd[0].events = POLLIN;
                               pollfd[1].fd = closeNotificationPipeForForwardingThread[1];
                               pollfd[1].events = POLLIN;
                               const int pollResult = fakeSocketPoll(pollfd, 2, -1);
                               if (pollResult > 0)
                               {
                                   if (pollfd[1].revents == POLLIN)
                                   {
                                       __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                                                           "exit_diag_app2js reason=bye_pipe fd=%d pid=%d",
                                                           currentFakeClientFd, getpid());
                                       fakeSocketClose(closeNotificationPipeForForwardingThread[1]);
                                       closeNotificationPipeForForwardingThread[1] = -1;
                                       fakeSocketClose(currentFakeClientFd);
                                       __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                                                           "exit_diag_app2js thread_exit pid=%d", getpid());
                                       markApp2jsStopped();
                                       return;
                                   }
                                   if (pollfd[0].revents == POLLIN)
                                   {
                                       int n = fakeSocketAvailableDataLength(currentFakeClientFd);
                                       if (n == 0)
                                       {
                                           __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                                                               "exit_diag_app2js reason=client_eof fd=%d pid=%d",
                                                               currentFakeClientFd, getpid());
                                           markApp2jsStopped();
                                           return;
                                       }
                                       std::vector<char> buf(n);
                                       n = fakeSocketRead(currentFakeClientFd, buf.data(), n);
                                       send2JS(ctx, buf);
                                   }
                               }
                               else
                               {
                                   __android_log_print(ANDROID_LOG_WARN, "LOActivity",
                                                       "exit_diag_app2js reason=poll_error result=%d fd=%d pid=%d",
                                                       pollResult, currentFakeClientFd, getpid());
                                   markApp2jsStopped();
                                   return;
                               }
                           }
                        }).detach();

            LOG_DBG("Actually sending to Online:" << fileURL);
            const std::string hullOMessage = fileURL + " " + std::to_string(g_currentMobileAppDocId);
            __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                                "hullo_send_url session=%d appDocId=%u bytes=%zu pid=%d",
                                session, g_currentMobileAppDocId, hullOMessage.size(), getpid());
            fakeSocketWriteQueue(currentFakeClientFd, hullOMessage.c_str(), hullOMessage.size());
        }
        else if (strcmp(string_value, "BYE") == 0)
        {
            LOG_DBG("Document window terminating on JavaScript side. Closing our end of the socket.");

            closeDocument();
        }
        else
        {
            // Send the message to COOLWSD
            fakeSocketWriteQueue(fakeClientFd, string_value, strlen(string_value));
        }
    }
    else
        LOG_DBG("From JS: cool: some object");
}

extern "C" jboolean libreofficekit_initialize(JNIEnv* env, jstring dataDir, jstring cacheDir, jstring apkFile, jobject assetManager);

/// Create the COOLWSD instance.
extern "C" JNIEXPORT void JNICALL
Java_org_libreoffice_androidlib_LOActivity_createCOOLWSD(JNIEnv *env, jobject instance, jstring dataDir, jstring cacheDir, jstring apkFile, jobject assetManager, jstring loadFileURL, jstring uiMode, jstring userName)
{
    fileURL = std::string(env->GetStringUTFChars(loadFileURL, nullptr));

    // remember the LOActivity class and object to be able to call back
    env->DeleteGlobalRef(g_loActivityClz);
    env->DeleteGlobalRef(g_loActivityObj);

    jclass clz = env->GetObjectClass(instance);
    g_loActivityClz = (jclass) env->NewGlobalRef(clz);
    g_loActivityObj = env->NewGlobalRef(instance);
    g_javaCallbacksEnabled = true;

    bool validUserName = false;
    const std::string documentUserName = javaStringToUtf8(env, userName, validUserName);

    // already initialized?
    if (lokInitialized)
    {
        g_javaCallbacksEnabled = false;
        __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                            "createCOOLWSD_reuse close_previous_doc pid=%d", getpid());
        closeDocument();
        waitForApp2jsIdleImpl(8000);
        rememberDocumentUserName(validUserName ? documentUserName : std::string());
        ensureCoolwsdThreadRunning();
        g_currentMobileAppDocId = g_mobileAppDocIdCounter++;
        fakeClientFd = fakeSocketSocket();
        g_coolwsdSessionGeneration++;
        g_hulloConnectedSession.store(-1);
        g_coolwsdReuseAwaitingHullO = true;
        __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                            "createCOOLWSD_reuse await_hullo session=%d appDocId=%u clientFd=%d serverFd=%d pid=%d",
                            g_coolwsdSessionGeneration.load(), g_currentMobileAppDocId, fakeClientFd,
                            coolwsd_server_socket_fd, getpid());
        g_javaCallbacksEnabled = true;
        return;
    }
    const std::string userInterfaceMode = std::string(env->GetStringUTFChars(uiMode, nullptr));
    setupKitEnvironment(userInterfaceMode);
    rememberDocumentUserName(validUserName ? documentUserName : std::string());
    lokInitialized = true;
    libreofficekit_initialize(env, dataDir, cacheDir, apkFile, assetManager);

    Util::setThreadName("main");

    fakeSocketSetLoggingCallback([](const std::string& line)
                                 {
                                     LOG_DBG(line);
                                 });

    fakeClientFd = fakeSocketSocket();
    g_currentMobileAppDocId = g_mobileAppDocIdCounter++;
    g_coolwsdSessionGeneration++;
    g_hulloConnectedSession.store(-1);
    __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                        "createCOOLWSD_first session=%d appDocId=%u clientFd=%d pid=%d",
                        g_coolwsdSessionGeneration.load(), g_currentMobileAppDocId, fakeClientFd,
                        getpid());
    ensureCoolwsdThreadRunning();
}

// Impress PDF export can abort inside liblo. Render each slide like a full-page
// editor tile. Only the print worker waits; JNI references never leave its thread.
extern "C"
JNIEXPORT jintArray JNICALL
Java_org_libreoffice_androidlib_LOActivity_renderPrintSlide(
        JNIEnv* env, jobject, jint part, jint expectedSession)
{
    const int session = g_coolwsdSessionGeneration.load();
    auto document = getLOKDocumentForAndroidOnly();
    auto* poll = KitSocketPoll::getMainPoll();
    if (!document || !poll || part < 0 || (part && expectedSession != session))
        return nullptr;

    using Frame = std::vector<jint>;
    auto render = [document, session, part]() -> Frame {
        if (session != g_coolwsdSessionGeneration.load()
                || document != getLOKDocumentForAndroidOnly()
                || document->getDocumentType() != LOK_DOCTYPE_PRESENTATION)
            return {};
        const int count = document->getParts();
        long width = 0, height = 0;
        document->getDocumentSize(&width, &height);
        if (part >= count || width <= 0 || height <= 0 || width > INT_MAX || height > INT_MAX)
            return {};
        const double scale = 2048.0 / std::max(width, height);
        const int w = std::max(1, int(width * scale + 0.5));
        const int h = std::max(1, int(height * scale + 0.5));
        Frame frame(4 + w * h);
        frame[0] = w;
        frame[1] = h;
        frame[2] = count;
        frame[3] = session;
        auto* pixels = reinterpret_cast<unsigned char*>(frame.data() + 4);
        document->paintPartTile(pixels, part, 0, w, h, 0, 0, width, height);
        // Convert premultiplied editor pixels to opaque Android ARGB on white.
        const bool bgra = document->getTileMode() == LOK_TILEMODE_BGRA;
        for (int i = 0; i < w * h; ++i, pixels += 4) {
            const int white = 255 - pixels[3];
            const int r = std::min(255, pixels[bgra ? 2 : 0] + white);
            const int g = std::min(255, pixels[1] + white);
            const int b = std::min(255, pixels[bgra ? 0 : 2] + white);
            frame[4 + i] = 0xff000000u | (r << 16) | (g << 8) | b;
        }
        return frame;
    };
    try {
        auto task = std::make_shared<std::packaged_task<Frame()>>(render);
        auto result = task->get_future();
        if (poll->getThreadOwner() == std::this_thread::get_id())
            (*task)();
        else
            poll->addCallback([task]() { (*task)(); });
        if (result.wait_for(std::chrono::seconds(30)) != std::future_status::ready)
            return nullptr;
        auto frame = result.get();
        if (frame.empty())
            return nullptr;
        auto array = env->NewIntArray(frame.size());
        if (array)
            env->SetIntArrayRegion(array, 0, frame.size(), frame.data());
        return array;
    } catch (const std::exception& e) {
        __android_log_print(ANDROID_LOG_ERROR, "LOActivity", "print_slide_error: %s", e.what());
        return nullptr;
    }
}

extern "C"
JNIEXPORT void JNICALL
Java_org_libreoffice_androidlib_LOActivity_saveAs(JNIEnv *env, jobject,
                                                  jstring fileUri_, jstring format_,
                                                  jstring options_) {
    const char *fileUri = env->GetStringUTFChars(fileUri_, 0);
    const char *format = env->GetStringUTFChars(format_, 0);
    const char *options = nullptr;
    if (options_ != nullptr)
        options = env->GetStringUTFChars(options_, 0);

    auto doc = getLOKDocumentForAndroidOnly();
    if (doc) {
        doc->saveAs(fileUri, format, options);
    } else {
        __android_log_print(ANDROID_LOG_WARN, "LOActivity",
                            "saveAs_skipped reason=null_lok_document format=%s",
                            format ? format : "");
    }

    env->ReleaseStringUTFChars(fileUri_, fileUri);
    env->ReleaseStringUTFChars(format_, format);
    if (options_ != nullptr)
        env->ReleaseStringUTFChars(options_, options);
}

namespace {
// iOS sends paste through the kit thread. Android used to run .uno:Paste on the
// UI thread; the next kit-thread mouse event then crashed in ScModelObj.
void postUnoOnLoMainThread(const std::string& command, const std::string& arguments, bool notify)
{
    std::shared_ptr<lok::Document> doc = getLOKDocumentForAndroidOnly();
    if (!doc)
        return;

    auto* poll = KitSocketPoll::getMainPoll();
    if (!poll || poll->getThreadOwner() == std::this_thread::get_id())
    {
        doc->postUnoCommand(command.c_str(), arguments.c_str(), notify);
        return;
    }

    __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                        "uno_posted_to_kit command=%s", command.c_str());
    poll->addCallback([doc, command, arguments, notify] {
        doc->postUnoCommand(command.c_str(), arguments.c_str(), notify);
    });
}
}

extern "C"
JNIEXPORT void JNICALL
Java_org_libreoffice_androidlib_LOActivity_postUnoCommand(JNIEnv* pEnv, jobject,
                                                          jstring command, jstring arguments, jboolean bNotifyWhenFinished)
{
    const char* pCommand = pEnv->GetStringUTFChars(command, nullptr);
    const char* pArguments = nullptr;
    if (arguments != nullptr)
        pArguments = pEnv->GetStringUTFChars(arguments, nullptr);

    postUnoOnLoMainThread(pCommand ? pCommand : "",
                          pArguments ? pArguments : "",
                          bNotifyWhenFinished == JNI_TRUE);

    pEnv->ReleaseStringUTFChars(command, pCommand);
    if (arguments != nullptr)
        pEnv->ReleaseStringUTFChars(arguments, pArguments);
}

static jstring tojstringAndFree(JNIEnv *env, char *str)
{
    if (!str)
        return env->NewStringUTF("");
    jstring ret = env->NewStringUTF(str);
    free(str);
    return ret;
}

extern "C"
JNIEXPORT jstring JNICALL
Java_org_libreoffice_androidlib_LOActivity_getTextSelection(JNIEnv* pEnv, jobject, jstring mimeType)
{
    if (!getLOKDocumentForAndroidOnly())
        return pEnv->NewStringUTF("");

    const char* pMimeType = pEnv->GetStringUTFChars(mimeType, nullptr);
    char* text = getLOKDocumentForAndroidOnly()->getTextSelection(pMimeType, nullptr);
    pEnv->ReleaseStringUTFChars(mimeType, pMimeType);

    return tojstringAndFree(pEnv, text);
}

const char* copyJavaString(JNIEnv* pEnv, jstring aJavaString)
{
    const char* pTemp = pEnv->GetStringUTFChars(aJavaString, nullptr);
    const char* pClone = strdup(pTemp);
    pEnv->ReleaseStringUTFChars(aJavaString, pTemp);
    return pClone;
}

extern "C"
JNIEXPORT jboolean JNICALL
Java_org_libreoffice_androidlib_LOActivity_getClipboardContent(JNIEnv *env, jobject, jobject lokClipboardData)
{
    bool bResult = false;
    std::unordered_set<std::string> seenMimeTypes;

    jclass jclazz = env->FindClass("java/util/ArrayList");
    jmethodID methodId_ArrayList_Add = env->GetMethodID(jclazz, "add", "(Ljava/lang/Object;)Z");

    jclass class_LokClipboardEntry = env->FindClass("org/libreoffice/androidlib/lok/LokClipboardEntry");
    jmethodID methodId_LokClipboardEntry_Constructor = env->GetMethodID(class_LokClipboardEntry, "<init>", "()V");
    jfieldID fieldId_LokClipboardEntry_Mime = env->GetFieldID(class_LokClipboardEntry , "mime", "Ljava/lang/String;");
    jfieldID fieldId_LokClipboardEntry_Data = env->GetFieldID(class_LokClipboardEntry, "data", "[B");

    jclass class_LokClipboardData = env->GetObjectClass(lokClipboardData);
    jfieldID fieldId_LokClipboardData_clipboardEntries = env->GetFieldID(class_LokClipboardData , "clipboardEntries", "Ljava/util/ArrayList;");

    auto appendClipboardResult = [&](const char** requestedMimeTypes) {
        size_t outCount = 0;
        char** outMimeTypes = nullptr;
        size_t* outSizes = nullptr;
        char** outStreams = nullptr;
        const bool fetched = getLOKDocumentForAndroidOnly()->getClipboard(
                requestedMimeTypes, &outCount, &outMimeTypes, &outSizes, &outStreams);
        if (!fetched) {
            LOG_DBG("failed to fetch mime-types");
            for (size_t i = 0; i < outCount; ++i) {
                if (outMimeTypes && outMimeTypes[i]) free(outMimeTypes[i]);
                if (outStreams && outStreams[i]) free(outStreams[i]);
            }
            free(outMimeTypes);
            free(outSizes);
            free(outStreams);
            return;
        }

        jobject entries = env->GetObjectField(lokClipboardData,
                                               fieldId_LokClipboardData_clipboardEntries);
        for (size_t i = 0; i < outCount; ++i) {
            const char* mime = outMimeTypes ? outMimeTypes[i] : nullptr;
            const char* bytes = outStreams ? outStreams[i] : nullptr;
            const size_t size = outSizes ? outSizes[i] : 0;
            if (mime && *mime && bytes && size > 0 && size <= 0x7fffffff
                    && seenMimeTypes.insert(mime).second) {
                jstring javaMime = env->NewStringUTF(mime);
                jbyteArray javaBytes = env->NewByteArray(static_cast<jsize>(size));
                if (javaMime && javaBytes && !env->ExceptionCheck()) {
                    env->SetByteArrayRegion(javaBytes, 0, static_cast<jsize>(size),
                                            reinterpret_cast<const jbyte*>(bytes));
                    if (!env->ExceptionCheck()) {
                        jobject entry = env->NewObject(class_LokClipboardEntry,
                                                       methodId_LokClipboardEntry_Constructor);
                        if (entry) {
                            env->SetObjectField(entry, fieldId_LokClipboardEntry_Mime, javaMime);
                            env->SetObjectField(entry, fieldId_LokClipboardEntry_Data, javaBytes);
                            if (!env->ExceptionCheck()) {
                                env->CallBooleanMethod(entries, methodId_ArrayList_Add, entry);
                                if (!env->ExceptionCheck())
                                    bResult = true;
                            }
                            env->DeleteLocalRef(entry);
                        }
                    }
                }
                if (env->ExceptionCheck()) {
                    env->ExceptionClear();
                }
                if (javaBytes) env->DeleteLocalRef(javaBytes);
                if (javaMime) env->DeleteLocalRef(javaMime);
            }
            // LOK transfers ownership of each flavor and each result array to the caller.
            if (outMimeTypes && outMimeTypes[i]) free(outMimeTypes[i]);
            if (outStreams && outStreams[i]) free(outStreams[i]);
        }
        if (entries) env->DeleteLocalRef(entries);
        free(outMimeTypes);
        free(outSizes);
        free(outStreams);
    };

    appendClipboardResult(nullptr);
    const char* mimeTypesHTML[] = { "text/plain;charset=utf-8", "text/html", nullptr };
    appendClipboardResult(mimeTypesHTML);

    return bResult;
}

extern "C"
JNIEXPORT jboolean JNICALL
Java_org_libreoffice_androidlib_LOActivity_setClipboardContent(JNIEnv *env, jobject, jobject lokClipboardData) {
    jclass class_ArrayList= env->FindClass("java/util/ArrayList");
    jmethodID methodId_ArrayList_ToArray = env->GetMethodID(class_ArrayList, "toArray", "()[Ljava/lang/Object;");

    jclass class_LokClipboardEntry = env->FindClass("org/libreoffice/androidlib/lok/LokClipboardEntry");
    jfieldID fieldId_LokClipboardEntry_Mime = env->GetFieldID(class_LokClipboardEntry , "mime", "Ljava/lang/String;");
    jfieldID fieldId_LokClipboardEntry_Data = env->GetFieldID(class_LokClipboardEntry, "data", "[B");

    jclass class_LokClipboardData = env->GetObjectClass(lokClipboardData);
    jfieldID fieldId_LokClipboardData_clipboardEntries = env->GetFieldID(class_LokClipboardData , "clipboardEntries", "Ljava/util/ArrayList;");

    jobject lokClipboardData_clipboardEntries = env->GetObjectField(lokClipboardData, fieldId_LokClipboardData_clipboardEntries);

    jobjectArray clipboardEntryArray = (jobjectArray) env->CallObjectMethod(lokClipboardData_clipboardEntries, methodId_ArrayList_ToArray);

    const size_t nEntrySize = env->GetArrayLength(clipboardEntryArray);
    if (nEntrySize == 0 || env->ExceptionCheck())
        return JNI_FALSE;

    std::vector<size_t> pSizes;
    std::vector<std::string> mimeStorage;
    std::vector<std::vector<char>> streamStorage;
    std::unordered_set<std::string> seenMimeTypes;

    for (size_t nEntryIndex = 0; nEntryIndex < nEntrySize; ++nEntryIndex)
    {
        jobject clipboardEntry = env->GetObjectArrayElement(clipboardEntryArray, nEntryIndex);
        if (!clipboardEntry) continue;

        jstring mimetype = (jstring) env->GetObjectField(clipboardEntry, fieldId_LokClipboardEntry_Mime);
        jbyteArray data = (jbyteArray) env->GetObjectField(clipboardEntry, fieldId_LokClipboardEntry_Data);
        if (!mimetype || !data || env->ExceptionCheck()) {
            if (mimetype) env->DeleteLocalRef(mimetype);
            if (data) env->DeleteLocalRef(data);
            env->DeleteLocalRef(clipboardEntry);
            if (env->ExceptionCheck()) env->ExceptionClear();
            continue;
        }

        const char* mimeChars = env->GetStringUTFChars(mimetype, nullptr);
        const jsize dataArrayLength = env->GetArrayLength(data);
        if (!mimeChars || dataArrayLength <= 0) {
            if (mimeChars) env->ReleaseStringUTFChars(mimetype, mimeChars);
            env->DeleteLocalRef(mimetype);
            env->DeleteLocalRef(data);
            env->DeleteLocalRef(clipboardEntry);
            if (env->ExceptionCheck()) env->ExceptionClear();
            continue;
        }
        std::string mime(mimeChars);
        env->ReleaseStringUTFChars(mimetype, mimeChars);
        if (!mime.empty() && seenMimeTypes.insert(mime).second) {
            std::vector<char> stream(static_cast<size_t>(dataArrayLength));
            env->GetByteArrayRegion(data, 0, dataArrayLength,
                                    reinterpret_cast<jbyte*>(stream.data()));
            if (!env->ExceptionCheck()) {
                mimeStorage.push_back(mime);
                pSizes.push_back(static_cast<size_t>(dataArrayLength));
                streamStorage.push_back(std::move(stream));
            } else {
                env->ExceptionClear();
            }
        }
        env->DeleteLocalRef(mimetype);
        env->DeleteLocalRef(data);
        env->DeleteLocalRef(clipboardEntry);
    }

    if (mimeStorage.empty()) return JNI_FALSE;
    std::vector<const char*> pMimeTypes;
    std::vector<const char*> pStreams;
    pMimeTypes.reserve(mimeStorage.size());
    pStreams.reserve(streamStorage.size());
    for (size_t i = 0; i < mimeStorage.size(); ++i) {
        pMimeTypes.push_back(mimeStorage[i].c_str());
        pStreams.push_back(streamStorage[i].data());
    }
    const bool success = getLOKDocumentForAndroidOnly()->setClipboard(
            mimeStorage.size(), pMimeTypes.data(), pSizes.data(), pStreams.data());
    return success ? JNI_TRUE : JNI_FALSE;
}

extern "C"
JNIEXPORT void JNICALL
Java_org_libreoffice_androidlib_LOActivity_paste(JNIEnv *env, jobject, jstring inMimeType, jbyteArray inData) {
    const char* mimeType = env->GetStringUTFChars(inMimeType, nullptr);

    size_t dataArrayLength = env->GetArrayLength(inData);
    char* dataArray = new char[dataArrayLength];
    env->GetByteArrayRegion(inData, 0, dataArrayLength, reinterpret_cast<jbyte*>(dataArray));
    getLOKDocumentForAndroidOnly()->paste(mimeType, dataArray, dataArrayLength);
    env->ReleaseStringUTFChars(inMimeType, mimeType);
}

extern "C"
JNIEXPORT void JNICALL
Java_org_libreoffice_androidlib_LOActivity_pasteAtCellOnKitThread(JNIEnv* env, jobject instance,
                                                            jstring inMimeType, jbyteArray inData,
                                                            jstring inRequestId, jstring inCellAddress,
                                                            jint viewId, jint part) {
    if (inMimeType == nullptr || inData == nullptr || inRequestId == nullptr)
        return;

    const char* mimeChars = env->GetStringUTFChars(inMimeType, nullptr);
    const char* requestChars = env->GetStringUTFChars(inRequestId, nullptr);
    if (mimeChars == nullptr || requestChars == nullptr) {
        if (mimeChars != nullptr)
            env->ReleaseStringUTFChars(inMimeType, mimeChars);
        if (requestChars != nullptr)
            env->ReleaseStringUTFChars(inRequestId, requestChars);
        return;
    }
    const std::string mimeType(mimeChars);
    const std::string requestId(requestChars);
    env->ReleaseStringUTFChars(inMimeType, mimeChars);
    env->ReleaseStringUTFChars(inRequestId, requestChars);

    bool validCell = false;
    const std::string cell = javaStringToUtf8(env, inCellAddress, validCell);
    validCell = validCell && !cell.empty()
            && std::all_of(cell.begin(), cell.end(), [](unsigned char c) {
                return (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
            });

    const jsize dataLength = env->GetArrayLength(inData);
    std::vector<char> data(static_cast<size_t>(dataLength));
    if (dataLength > 0)
        env->GetByteArrayRegion(inData, 0, dataLength, reinterpret_cast<jbyte*>(data.data()));
    if (env->ExceptionCheck()) {
        env->ExceptionClear();
        return;
    }

    std::shared_ptr<lok::Document> document = getLOKDocumentForAndroidOnly();
    const int session = g_coolwsdSessionGeneration.load();
    const int actionGeneration = g_androidPendingKitActionGeneration.load();
    jobject activity = env->NewGlobalRef(instance);
    jclass activityClass = static_cast<jclass>(env->NewGlobalRef(env->GetObjectClass(instance)));
    if (activity == nullptr || activityClass == nullptr) {
        if (activity != nullptr)
            env->DeleteGlobalRef(activity);
        if (activityClass != nullptr)
            env->DeleteGlobalRef(activityClass);
        return;
    }

    auto finish = [activity, activityClass, requestId](bool success) {
        JNIThreadContext context;
        JNIEnv* callbackEnv = context.getEnv();
        if (callbackEnv == nullptr)
        {
            LOG_ERR("Unable to obtain JNIEnv for native paste result callback");
            return;
        }
        jmethodID callback = callbackEnv->GetMethodID(activityClass, "onNativePasteResult",
                                                       "(Ljava/lang/String;Z)V");
        if (callback != nullptr) {
            jstring request = callbackEnv->NewStringUTF(requestId.c_str());
            callbackEnv->CallVoidMethod(activity, callback, request,
                                        success ? JNI_TRUE : JNI_FALSE);
            callbackEnv->DeleteLocalRef(request);
        }
        if (callbackEnv->ExceptionCheck())
            callbackEnv->ExceptionClear();
        callbackEnv->DeleteGlobalRef(activityClass);
        callbackEnv->DeleteGlobalRef(activity);
    };

    if (!document) {
        finish(false);
        return;
    }
    auto paste = [document, session, actionGeneration, mimeType, cell, validCell, viewId, part,
                  data = std::move(data), finish]() mutable {
        const bool currentSession = session == g_coolwsdSessionGeneration.load();
        const bool currentActionGeneration =
                actionGeneration == g_androidPendingKitActionGeneration.load();
        const bool currentDocument = document == getLOKDocumentForAndroidOnly();
        const bool currentTarget = cell.empty() || (validCell
                && document->getDocumentType() == LOK_DOCTYPE_SPREADSHEET
                && document->getView() == viewId && document->getPart() == part);
        if (!currentSession || !currentActionGeneration || !currentDocument || !currentTarget) {
            finish(false);
            return;
        }
        if (!cell.empty()) {
            const std::string arguments = "{\"ToPoint\":{\"type\":\"string\",\"value\":\"" + cell
                    + "\"},\"SynchronMode\":{\"type\":\"boolean\",\"value\":true}}";
            document->postUnoCommand(".uno:GoToCell", arguments.c_str(), false);
        }
        const bool success = !mimeType.empty()
                && document->paste(mimeType.c_str(), data.data(), data.size());
        finish(success);
    };

    auto* poll = KitSocketPoll::getMainPoll();
    if (!poll) {
        finish(false);
    } else if (poll->getThreadOwner() == std::this_thread::get_id()) {
        paste();
    } else {
        poll->addCallback(std::move(paste));
    }
}

extern "C"
JNIEXPORT void JNICALL
Java_org_libreoffice_androidlib_LOActivity_executeCalcDataCommandsOnKitThread(
        JNIEnv* env, jobject instance, jstring inRequestId, jobjectArray inCommands,
        jobjectArray inArguments, jint viewId, jint part)
{
    bool requestValid = false;
    const std::string requestId = javaStringToUtf8(env, inRequestId, requestValid);
    if (!requestValid || requestId.empty())
        return;
    const jsize count = inCommands ? env->GetArrayLength(inCommands) : 0;
    bool valid = count > 0 && inArguments && env->GetArrayLength(inArguments) == count;
    std::vector<std::pair<std::string, std::string>> steps;
    for (jsize i = 0; valid && i < count; ++i)
    {
        auto commandValue = static_cast<jstring>(env->GetObjectArrayElement(inCommands, i));
        auto argsValue = static_cast<jstring>(env->GetObjectArrayElement(inArguments, i));
        bool commandValid = false;
        bool argsValid = false;
        auto command = javaStringToUtf8(env, commandValue, commandValid);
        auto args = javaStringToUtf8(env, argsValue, argsValid);
        if (commandValue) env->DeleteLocalRef(commandValue);
        if (argsValue) env->DeleteLocalRef(argsValue);
        valid = commandValid && argsValid && !command.empty() && !args.empty();
        steps.emplace_back(std::move(command), std::move(args));
    }
    if (env->ExceptionCheck())
    {
        env->ExceptionClear();
        valid = false;
    }

    auto activity = env->NewGlobalRef(instance);
    if (!activity)
        return;
    auto finish = [activity, requestId](bool success) {
        JNIThreadContext context;
        JNIEnv* callbackEnv = context.getEnv();
        if (!callbackEnv) return;
        jclass cls = callbackEnv->GetObjectClass(activity);
        jmethodID method = cls ? callbackEnv->GetMethodID(cls, "onNativePasteResult",
                                                        "(Ljava/lang/String;Z)V") : nullptr;
        if (method)
        {
            jstring id = callbackEnv->NewStringUTF(requestId.c_str());
            if (id)
            {
                callbackEnv->CallVoidMethod(activity, method, id, success ? JNI_TRUE : JNI_FALSE);
                callbackEnv->DeleteLocalRef(id);
            }
        }
        if (callbackEnv->ExceptionCheck()) callbackEnv->ExceptionClear();
        if (cls) callbackEnv->DeleteLocalRef(cls);
        callbackEnv->DeleteGlobalRef(activity);
    };
    auto* poll = KitSocketPoll::getMainPoll();
    auto document = getLOKDocumentForAndroidOnly();
    if (!valid || !poll || !document)
    {
        finish(false);
        return;
    }
    const int session = g_coolwsdSessionGeneration.load();
    const int actionGeneration = g_androidPendingKitActionGeneration.load();
    auto apply = [document, session, actionGeneration, viewId, part, steps = std::move(steps), finish] {
        if (session != g_coolwsdSessionGeneration.load()
                || actionGeneration != g_androidPendingKitActionGeneration.load()
                || document != getLOKDocumentForAndroidOnly()
                || document->getDocumentType() != LOK_DOCTYPE_SPREADSHEET
                || document->getView() != viewId || document->getPart() != part)
        {
            finish(false);
            return;
        }
        try
        {
            for (size_t index = 0; index < steps.size(); ++index)
            {
                const auto& [command, args] = steps[index];
                // These arguments are JSON objects built by the Java executor.
                std::string syncArgs = args.substr(0, args.size() - 1);
                if (syncArgs.size() > 1) syncArgs += ',';
                syncArgs += R"("SynchronMode":{"type":"boolean","value":true}})";
                const bool notify = index + 1 == steps.size();
                document->postUnoCommand(command.c_str(), syncArgs.c_str(), notify);
            }
            finish(true);
        }
        catch (const std::exception& error)
        {
            __android_log_print(ANDROID_LOG_WARN, "LOActivity",
                    "calc_data_process_native_error reason=%s", error.what());
            finish(false);
        }
    };
    if (poll->getThreadOwner() == std::this_thread::get_id())
        apply();
    else
        poll->addCallback(std::move(apply));
}

extern "C"
JNIEXPORT void JNICALL
Java_org_libreoffice_androidlib_LOActivity_insertCalcChartOnKitThread(
        JNIEnv* env, jobject instance, jstring inRequestId, jstring inArguments,
        jobjectArray inCells, jobjectArray inFormulas, jint viewId, jint part)
{
    if (!inRequestId || !inArguments || !inCells || !inFormulas)
        return;
    bool validRequest = false;
    bool validArguments = false;
    const std::string requestId = javaStringToUtf8(env, inRequestId, validRequest);
    const std::string arguments = javaStringToUtf8(env, inArguments, validArguments);
    const jsize count = env->GetArrayLength(inCells);
    bool valid = validRequest && validArguments && !requestId.empty() && !arguments.empty()
            && env->GetArrayLength(inFormulas) == count && viewId >= 0 && part >= 0;
    std::vector<std::pair<std::string, std::string>> operations;
    for (jsize i = 0; valid && i < count; ++i)
    {
        auto cellValue = static_cast<jstring>(env->GetObjectArrayElement(inCells, i));
        auto formulaValue = static_cast<jstring>(env->GetObjectArrayElement(inFormulas, i));
        bool validCell = false;
        bool validFormula = false;
        std::string cell = javaStringToUtf8(env, cellValue, validCell);
        std::string formula = javaStringToUtf8(env, formulaValue, validFormula);
        if (cellValue) env->DeleteLocalRef(cellValue);
        if (formulaValue) env->DeleteLocalRef(formulaValue);
        valid = validCell && validFormula && !cell.empty() && !formula.empty()
                && formula[0] == '=' && formula.find_first_of("\r\n\t") == std::string::npos
                && std::all_of(cell.begin(), cell.end(), [](unsigned char c) {
                    return (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
                });
        operations.emplace_back(std::move(cell), std::move(formula));
    }
    if (env->ExceptionCheck())
    {
        env->ExceptionClear();
        valid = false;
    }
    auto document = getLOKDocumentForAndroidOnly();
    auto* poll = KitSocketPoll::getMainPoll();
    const int session = g_coolwsdSessionGeneration.load();
    const int actionGeneration = g_androidPendingKitActionGeneration.load();
    jobject activity = env->NewGlobalRef(instance);
    jclass activityClass = static_cast<jclass>(env->NewGlobalRef(env->GetObjectClass(instance)));
    if (activity == nullptr || activityClass == nullptr) {
        if (activity != nullptr)
            env->DeleteGlobalRef(activity);
        if (activityClass != nullptr)
            env->DeleteGlobalRef(activityClass);
        return;
    }

    auto finish = [activity, activityClass, requestId](bool success) {
        JNIThreadContext context;
        JNIEnv* callbackEnv = context.getEnv();
        if (callbackEnv == nullptr)
        {
            LOG_ERR("Unable to obtain JNIEnv for native paste result callback");
            return;
        }
        jmethodID callback = callbackEnv->GetMethodID(activityClass, "onNativePasteResult",
                                                       "(Ljava/lang/String;Z)V");
        if (callback != nullptr && !success) {
            jstring request = callbackEnv->NewStringUTF(requestId.c_str());
            callbackEnv->CallVoidMethod(activity, callback, request, JNI_FALSE);
            callbackEnv->DeleteLocalRef(request);
        }
        if (callbackEnv->ExceptionCheck())
            callbackEnv->ExceptionClear();
        callbackEnv->DeleteGlobalRef(activityClass);
        callbackEnv->DeleteGlobalRef(activity);
    };

    if (!valid || !document || !poll)
    {
        finish(false);
        return;
    }
    auto insert = [document, session, actionGeneration, viewId, part, arguments,
                   operations = std::move(operations), finish] {
        if (session != g_coolwsdSessionGeneration.load()
                || actionGeneration != g_androidPendingKitActionGeneration.load()
                || getLOKDocumentForAndroidOnly() != document
                || document->getDocumentType() != LOK_DOCTYPE_SPREADSHEET
                || document->getView() != viewId || document->getPart() != part)
        {
            finish(false);
            return;
        }
        try
        {
            for (const auto& operation : operations)
            {
                const auto& [cell, formula] = operation;
                const std::string goTo = "{\"ToPoint\":{\"type\":\"string\",\"value\":\"" + cell
                        + "\"},\"SynchronMode\":{\"type\":\"boolean\",\"value\":true}}";
                document->postUnoCommand(".uno:GoToCell", goTo.c_str(), false);
                if (!document->paste("text/plain;charset=utf-8", formula.data(), formula.size()))
                {
                    __android_log_print(ANDROID_LOG_WARN, "LOActivity",
                            "calc_chart_preprocess_failed cell=%s", cell.c_str());
                    finish(false);
                    return;
                }
            }
            document->postUnoCommand(".uno:InsertObjectChart", arguments.c_str(), true);
            finish(true);
        }
        catch (const std::exception& error)
        {
            __android_log_print(ANDROID_LOG_WARN, "LOActivity",
                    "calc_chart_insert_failed reason=%s", error.what());
            finish(false);
        }
    };
    if (poll->getThreadOwner() == std::this_thread::get_id())
        insert();
    else
        poll->addCallback(std::move(insert));
}

extern "C"
JNIEXPORT void JNICALL
Java_org_libreoffice_androidlib_LOActivity_invalidatePendingKitActions(JNIEnv*, jobject) {
    g_androidPendingKitActionGeneration++;
}

namespace {
std::string javaStringToUtf8(JNIEnv* env, jstring value, bool& valid)
{
    valid = false;
    if (value == nullptr)
        return {};
    const jsize length = env->GetStringLength(value);
    const jchar* chars = env->GetStringChars(value, nullptr);
    if (chars == nullptr)
        return {};

    std::string result;
    result.reserve(static_cast<size_t>(length) * 3);
    for (jsize i = 0; i < length; ++i)
    {
        uint32_t codePoint = chars[i];
        if (codePoint >= 0xD800 && codePoint <= 0xDBFF)
        {
            if (i + 1 >= length || chars[i + 1] < 0xDC00 || chars[i + 1] > 0xDFFF)
            {
                env->ReleaseStringChars(value, chars);
                return {};
            }
            codePoint = 0x10000 + ((codePoint - 0xD800) << 10) + (chars[++i] - 0xDC00);
        }
        else if (codePoint >= 0xDC00 && codePoint <= 0xDFFF)
        {
            env->ReleaseStringChars(value, chars);
            return {};
        }

        if (codePoint <= 0x7F)
            result.push_back(static_cast<char>(codePoint));
        else if (codePoint <= 0x7FF)
        {
            result.push_back(static_cast<char>(0xC0 | (codePoint >> 6)));
            result.push_back(static_cast<char>(0x80 | (codePoint & 0x3F)));
        }
        else if (codePoint <= 0xFFFF)
        {
            result.push_back(static_cast<char>(0xE0 | (codePoint >> 12)));
            result.push_back(static_cast<char>(0x80 | ((codePoint >> 6) & 0x3F)));
            result.push_back(static_cast<char>(0x80 | (codePoint & 0x3F)));
        }
        else
        {
            result.push_back(static_cast<char>(0xF0 | (codePoint >> 18)));
            result.push_back(static_cast<char>(0x80 | ((codePoint >> 12) & 0x3F)));
            result.push_back(static_cast<char>(0x80 | ((codePoint >> 6) & 0x3F)));
            result.push_back(static_cast<char>(0x80 | (codePoint & 0x3F)));
        }
    }
    env->ReleaseStringChars(value, chars);
    valid = true;
    return result;
}
}

// Both extraction and application run on the document's kit thread.
// Selection may change while the confirmation dialog enters edit mode. Content,
// formatting and geometry remain part of the optimistic concurrency snapshot.
static std::string typesetContentSnapshot(const std::string& json)
{
    auto document = Poco::JSON::Parser().parse(json).extract<Poco::JSON::Object::Ptr>();
    auto slides = document->getObject("DocStructure")->getObject("Slides");
    for (auto& entry : *slides)
    {
        auto slide = entry.second.extract<Poco::JSON::Object::Ptr>();
        slide->remove("SelectedObjects");
        auto objects = slide->getObject("Objects");
        if (objects)
            for (auto& object : *objects)
            {
                auto textObject = object.second.extract<Poco::JSON::Object::Ptr>();
                textObject->remove("ActiveSelection");
            }
    }
    std::ostringstream result;
    document->stringify(result);
    return result.str();
}

static void requestImpressStructureOnKitThread(
        JNIEnv* env, jobject instance, jstring inRequestId, jbyteArray inExpected,
        jstring inArguments, jint view, jint part, const char* callbackName)
{
    bool validRequest = false;
    bool validArguments = false;
    const std::string requestId = javaStringToUtf8(env, inRequestId, validRequest);
    const std::string arguments = javaStringToUtf8(env, inArguments, validArguments);
    if (!validRequest || !validArguments)
        return;
    const bool applying = inExpected != nullptr;
    std::string expected;
    if (applying)
    {
        const jsize length = env->GetArrayLength(inExpected);
        expected.resize(length);
        env->GetByteArrayRegion(inExpected, 0, length, reinterpret_cast<jbyte*>(expected.data()));
        if (env->ExceptionCheck())
            return;
    }
    auto document = getLOKDocumentForAndroidOnly();
    const int session = g_coolwsdSessionGeneration.load();
    const int generation = g_androidPendingKitActionGeneration.load();
    jobject activity = env->NewGlobalRef(instance);
    jclass activityClass = static_cast<jclass>(env->NewGlobalRef(env->GetObjectClass(instance)));
    if (!activity || !activityClass)
    {
        if (activity) env->DeleteGlobalRef(activity);
        if (activityClass) env->DeleteGlobalRef(activityClass);
        return;
    }
    auto finish = [activity, activityClass, requestId, callbackName](const std::string* structure,
            int resultView, int resultPart, bool success, const char* reason) {
        JNIThreadContext context;
        JNIEnv* callbackEnv = context.getEnv();
        if (!callbackEnv)
            return;
        jmethodID callback = callbackEnv->GetMethodID(activityClass, callbackName,
                "(Ljava/lang/String;[BIIZLjava/lang/String;)V");
        if (callback)
        {
            jstring request = callbackEnv->NewStringUTF(requestId.c_str());
            jstring message = callbackEnv->NewStringUTF(reason);
            jbyteArray bytes = nullptr;
            if (structure)
            {
                bytes = callbackEnv->NewByteArray(structure->size());
                if (bytes)
                    callbackEnv->SetByteArrayRegion(bytes, 0, structure->size(),
                            reinterpret_cast<const jbyte*>(structure->data()));
            }
            if (!callbackEnv->ExceptionCheck())
                callbackEnv->CallVoidMethod(activity, callback, request, bytes,
                        resultView, resultPart, success ? JNI_TRUE : JNI_FALSE, message);
            if (bytes) callbackEnv->DeleteLocalRef(bytes);
            callbackEnv->DeleteLocalRef(message);
            callbackEnv->DeleteLocalRef(request);
        }
        if (callbackEnv->ExceptionCheck()) callbackEnv->ExceptionClear();
        callbackEnv->DeleteGlobalRef(activityClass);
        callbackEnv->DeleteGlobalRef(activity);
    };
    auto action = [document, session, generation, expected, arguments, applying, view, part, finish, callbackName]() {
        if (!document || document != getLOKDocumentForAndroidOnly()
                || session != g_coolwsdSessionGeneration.load()
                || generation != g_androidPendingKitActionGeneration.load()
                || document->getDocumentType() != LOK_DOCTYPE_PRESENTATION)
        {
            finish(nullptr, view, part, false, "document_changed");
            return;
        }
        try
        {
            const int currentView = document->getView();
            const int currentPart = document->getPart();
            std::unique_ptr<char, decltype(&std::free)> raw(
                    document->getCommandValues(".uno:ExtractDocumentStructure?filter=slides&typeset=1"), &std::free);
            if (!raw || !*raw)
            {
                __android_log_print(ANDROID_LOG_WARN, "LOActivity",
                        "impress_typeset_structure result=unavailable part=%d view=%d", currentPart, currentView);
                finish(nullptr, currentView, currentPart, false, "structure_unavailable");
                return;
            }
            const std::string structure(raw.get());
            __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                    "impress_typeset_structure result=ok part=%d view=%d bytes=%zu applying=%d",
                    currentPart, currentView, structure.size(), applying ? 1 : 0);
            if (!applying)
            {
                finish(&structure, currentView, currentPart, true, "extracted");
                return;
            }
            if (view != currentView || part != currentPart || (std::string(callbackName) == "onNativeImpressTextResult" ? expected != structure
                    : typesetContentSnapshot(expected) != typesetContentSnapshot(structure)) || arguments.empty())
            {
                finish(nullptr, currentView, currentPart, false, "target_changed");
                return;
            }
            document->postUnoCommand(".uno:TransformDocumentStructure", arguments.c_str(), true);
            if (std::string(callbackName) == "onNativeImpressTextResult") {
                std::unique_ptr<char, decltype(&std::free)> updated(
                        document->getCommandValues(".uno:ExtractDocumentStructure?filter=slides&typeset=1"), &std::free);
                if (!updated || !*updated) {
                    finish(nullptr, currentView, currentPart, false, "verification_unavailable");
                    return;
                }
                const std::string result(updated.get());
                finish(&result, currentView, currentPart, true, "applied");
            } else {
                finish(nullptr, currentView, currentPart, true, "dispatched");
            }
        }
        catch (const std::exception& error)
        {
            LOG_ERR("Impress typeset failed: " << error.what());
            finish(nullptr, view, part, false, error.what());
        }
    };
    auto* poll = KitSocketPoll::getMainPoll();
    if (!poll)
        finish(nullptr, view, part, false, "kit_unavailable");
    else if (poll->getThreadOwner() == std::this_thread::get_id())
        action();
    else
        poll->addCallback(std::move(action));
}


extern "C" JNIEXPORT void JNICALL
Java_org_libreoffice_androidlib_LOActivity_requestImpressTypesetOnKitThread(
        JNIEnv* env, jobject instance, jstring requestId, jbyteArray expected,
        jstring arguments, jint view, jint part)
{
    requestImpressStructureOnKitThread(env, instance, requestId, expected,
            arguments, view, part, "onNativeImpressTypesetResult");
}

extern "C" JNIEXPORT void JNICALL
Java_org_libreoffice_androidlib_LOActivity_requestImpressTextOnKitThread(
        JNIEnv* env, jobject instance, jstring requestId, jbyteArray expected,
        jstring arguments, jint view, jint part)
{
    requestImpressStructureOnKitThread(env, instance, requestId, expected,
            arguments, view, part, "onNativeImpressTextResult");
}

extern "C"
JNIEXPORT void JNICALL
Java_org_libreoffice_androidlib_LOActivity_appendContinueWriteOnKitThread(
        JNIEnv* env, jobject instance, jstring expectedSelection_, jbyteArray html_,
        jstring requestId_, jint viewId)
{
    bool validSelection = false;
    const std::string expectedSelection = javaStringToUtf8(env, expectedSelection_, validSelection);
    if (html_ == nullptr || requestId_ == nullptr)
        return;

    const char* requestChars = env->GetStringUTFChars(requestId_, nullptr);
    if (requestChars == nullptr)
        return;
    const std::string requestId(requestChars);
    env->ReleaseStringUTFChars(requestId_, requestChars);

    const jsize htmlLength = env->GetArrayLength(html_);
    std::vector<char> html(static_cast<size_t>(htmlLength));
    if (htmlLength > 0)
        env->GetByteArrayRegion(html_, 0, htmlLength, reinterpret_cast<jbyte*>(html.data()));
    if (env->ExceptionCheck())
    {
        env->ExceptionClear();
        return;
    }

    std::shared_ptr<lok::Document> document = getLOKDocumentForAndroidOnly();
    const int session = g_coolwsdSessionGeneration.load();
    const int actionGeneration = g_androidPendingKitActionGeneration.load();
    auto* poll = KitSocketPoll::getMainPoll();
    jobject activity = env->NewGlobalRef(instance);
    jclass activityClass = static_cast<jclass>(env->NewGlobalRef(env->GetObjectClass(instance)));
    if (activity == nullptr || activityClass == nullptr)
    {
        if (activity != nullptr)
            env->DeleteGlobalRef(activity);
        if (activityClass != nullptr)
            env->DeleteGlobalRef(activityClass);
        return;
    }

    auto finish = [activity, activityClass, requestId](bool success) {
        JNIThreadContext context;
        JNIEnv* callbackEnv = context.getEnv();
        if (callbackEnv == nullptr)
        {
            LOG_ERR("Unable to obtain JNIEnv for native paste result callback");
            return;
        }
        jmethodID callback = callbackEnv->GetMethodID(activityClass, "onNativePasteResult",
                                                       "(Ljava/lang/String;Z)V");
        if (callback != nullptr)
        {
            jstring request = callbackEnv->NewStringUTF(requestId.c_str());
            callbackEnv->CallVoidMethod(activity, callback, request,
                                        success ? JNI_TRUE : JNI_FALSE);
            callbackEnv->DeleteLocalRef(request);
        }
        if (callbackEnv->ExceptionCheck())
            callbackEnv->ExceptionClear();
        callbackEnv->DeleteGlobalRef(activityClass);
        callbackEnv->DeleteGlobalRef(activity);
    };

    if (!document || !poll || !validSelection || expectedSelection.empty() || html.empty() || viewId < 0)
    {
        __android_log_print(ANDROID_LOG_WARN, "LOActivity",
                "continue_write_insert_rejected reason=invalid_context document=%d poll=%d selection=%d html=%zu view=%d",
                document ? 1 : 0, poll ? 1 : 0, validSelection && !expectedSelection.empty(), html.size(), viewId);
        finish(false);
        return;
    }

    auto append = [document, session, actionGeneration, viewId, expectedSelection,
                   html = std::move(html), finish]() mutable {
        bool success = false;
        const bool sameDocument = session == g_coolwsdSessionGeneration.load()
                && actionGeneration == g_androidPendingKitActionGeneration.load()
                && getLOKDocumentForAndroidOnly() == document;
        if (!sameDocument)
        {
            __android_log_print(ANDROID_LOG_WARN, "LOActivity",
                    "continue_write_insert_rejected reason=stale_document");
            finish(false);
            return;
        }

        const int previousView = document->getView();
        std::vector<int> viewIds(std::max(1, document->getViewsCount()), -1);
        const bool originalViewExists = document->getViewIds(viewIds.data(), viewIds.size())
                && std::find(viewIds.begin(), viewIds.end(), viewId) != viewIds.end();
        if (originalViewExists && previousView != viewId)
            document->setView(viewId);
        if (originalViewExists && document->getView() == viewId)
        {
            char* selected = document->getTextSelection("text/plain;charset=utf-8", nullptr);
            const std::string actualSelection = selected == nullptr ? "" : selected;
            free(selected);
            __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                    "continue_write_insert_selection matches=%d expectedBytes=%zu actualBytes=%zu",
                    actualSelection == expectedSelection, expectedSelection.size(), actualSelection.size());
            if (actualSelection == expectedSelection
                    && actionGeneration == g_androidPendingKitActionGeneration.load())
            {
                document->postUnoCommand(".uno:GoRight",
                        R"({"SynchronMode":{"type":"boolean","value":true}})", false);
                char* remaining = document->getTextSelection("text/plain;charset=utf-8", nullptr);
                const bool collapsed = remaining == nullptr || remaining[0] == '\0';
                free(remaining);
                __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                        "continue_write_insert_collapse command=GoRight collapsed=%d", collapsed);
                if (collapsed && session == g_coolwsdSessionGeneration.load()
                        && actionGeneration == g_androidPendingKitActionGeneration.load()
                        && getLOKDocumentForAndroidOnly() == document)
                {
                    success = document->paste("text/html", html.data(), html.size());
                }
            }
        }
        else
        {
            __android_log_print(ANDROID_LOG_WARN, "LOActivity",
                    "continue_write_insert_rejected reason=invalid_view requested=%d current=%d exists=%d",
                    viewId, previousView, originalViewExists);
        }
        if (originalViewExists && previousView != viewId
                && std::find(viewIds.begin(), viewIds.end(), previousView) != viewIds.end())
            document->setView(previousView);
        finish(success);
    };

    if (poll->getThreadOwner() == std::this_thread::get_id())
        append();
    else
        poll->addCallback(std::move(append));
}

extern "C"
JNIEXPORT void JNICALL
Java_org_libreoffice_androidlib_LOActivity_setImpressMasterBackgroundOnKitThread(
    JNIEnv* env, jobject instance, jstring inRequestId, jstring inDocumentSessionId,
    jint viewId, jint part, jboolean visible)
{
    if (!inRequestId || !inDocumentSessionId) return;
    const char* requestChars = env->GetStringUTFChars(inRequestId, nullptr);
    const char* sessionChars = env->GetStringUTFChars(inDocumentSessionId, nullptr);
    if (!requestChars || !sessionChars) {
        if (requestChars) env->ReleaseStringUTFChars(inRequestId, requestChars);
        if (sessionChars) env->ReleaseStringUTFChars(inDocumentSessionId, sessionChars);
        return;
    }
    const std::string requestId(requestChars);
    const std::string documentSession(sessionChars);
    env->ReleaseStringUTFChars(inRequestId, requestChars);
    env->ReleaseStringUTFChars(inDocumentSessionId, sessionChars);

    auto document = getLOKDocumentForAndroidOnly();
    auto* poll = KitSocketPoll::getMainPoll();
    const int session = g_coolwsdSessionGeneration.load();
    const int actionGeneration = g_androidPendingKitActionGeneration.load();
    jobject activity = env->NewGlobalRef(instance);
    jclass activityClass = static_cast<jclass>(env->NewGlobalRef(env->GetObjectClass(instance)));
    if (!activity || !activityClass) {
        if (activity) env->DeleteGlobalRef(activity);
        if (activityClass) env->DeleteGlobalRef(activityClass);
        return;
    }
    auto finish = [activity, activityClass, requestId](bool success, bool changed) {
        JNIThreadContext context;
        JNIEnv* callbackEnv = context.getEnv();
        if (callbackEnv) {
            jmethodID callback = callbackEnv->GetMethodID(activityClass,
                    "onNativeImpressBackgroundResult", "(Ljava/lang/String;ZZ)V");
            if (callback) {
                jstring request = callbackEnv->NewStringUTF(requestId.c_str());
                callbackEnv->CallVoidMethod(activity, callback, request,
                        success ? JNI_TRUE : JNI_FALSE, changed ? JNI_TRUE : JNI_FALSE);
                callbackEnv->DeleteLocalRef(request);
            }
            if (callbackEnv->ExceptionCheck()) callbackEnv->ExceptionClear();
            callbackEnv->DeleteGlobalRef(activityClass);
            callbackEnv->DeleteGlobalRef(activity);
        }
    };
    if (!document || !poll) {
        finish(false, false);
        return;
    }
    auto apply = [document, session, actionGeneration, documentSession, viewId, part, visible, finish] {
        const bool current = session == g_coolwsdSessionGeneration.load()
                && actionGeneration == g_androidPendingKitActionGeneration.load()
                && document == getLOKDocumentForAndroidOnly();
        // Symbols used here live inside liblo-native-code.so and are not exported.
        __android_log_print(ANDROID_LOG_INFO, "LOActivity",
                "impress_background_core_fail reason=lo_core_symbols_not_exported current=%d session=%s view=%d part=%d visible=%d",
                current && !documentSession.empty() ? 1 : 0,
                documentSession.c_str(), viewId, part, visible ? 1 : 0);
        finish(false, false);
    };
    if (poll->getThreadOwner() == std::this_thread::get_id()) apply();
    else poll->addCallback(std::move(apply));
}

extern "C"
JNIEXPORT jstring JNICALL
Java_org_libreoffice_androidlib_COWebViewClient_getEmbeddedMediaPath(JNIEnv *env, jobject, jstring inTag) {
    std::string tag = copyJavaString(env, inTag);
    std::string mediaPath = getDocumentBrokerForAndroidOnly()->getEmbeddedMediaPath(tag);
    return env->NewStringUTF(mediaPath.c_str());
}

/* vim:set shiftwidth=4 softtabstop=4 expandtab cinoptions=b1,g0,N-s cinkeys+=0=break: */
