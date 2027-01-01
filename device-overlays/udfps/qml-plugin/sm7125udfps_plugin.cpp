#include <QMetaObject>
#include <QPointer>
#include <QQmlExtensionPlugin>
#include <QQuickItem>
#include <QQuickWindow>
#include <QtQml>

#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdlib>
#include <fcntl.h>
#include <mutex>
#include <thread>
#include <unistd.h>

namespace {

constexpr const char *kDimlayerPath = "/sys/kernel/oppo_display/dimlayer_hbm";
constexpr const char *kFpPressPath = "/sys/kernel/oppo_display/notify_fppress";
constexpr const char *kHbmPath = "/sys/kernel/oppo_display/hbm";
constexpr const char *kDimAlphaPath = "/sys/kernel/oppo_display/dim_alpha";
constexpr int kFrameWaitTimeoutMs = 800;
constexpr int kDisarmCommitDelayMs = 30;
constexpr qreal kDefaultMaskAlpha = 194.0 / 255.0;

void writeSysfs(const char *path, const char *value) {
    const int fd = ::open(path, O_WRONLY | O_CLOEXEC);
    if (fd >= 0) {
        const ssize_t n = ::write(fd, value, 1);
        (void)n;
        ::close(fd);
    }
}

int readSysfsInt(const char *path) {
    const int fd = ::open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        return -1;
    }
    char buf[32] = {};
    const ssize_t n = ::read(fd, buf, sizeof(buf) - 1);
    ::close(fd);
    return (n > 0) ? static_cast<int>(std::strtol(buf, nullptr, 10)) : -1;
}

// Synchronizes SM7125 optical UDFPS sysfs transitions with Qt Quick frames so
// the kernel cutout (443,2100,194,194) and QML cutoutCornerMask commit together:
//   ON:  worker writes dimlayer_hbm=1, notify_fppress=1 (INCLUSIVE dim, no
//        cutout), pushes kernel dim_alpha + maskActive=true, then
//        afterRendering() writes hbm=1 right before eglSwapBuffers().
//   OFF: close the hardware cutout just before swapping the unmasked frame.
//        Keep full-panel dimming until that frame is queued, then release
//        the panel and finish the fingerprint commit before arming a retry.
class UdfpsHbm : public QQuickItem {
    Q_OBJECT
    Q_PROPERTY(bool maskActive READ maskActive NOTIFY maskActiveChanged)
    Q_PROPERTY(qreal maskAlpha READ maskAlpha NOTIFY maskAlphaChanged)
public:
    explicit UdfpsHbm(QQuickItem *parent = nullptr)
        : QQuickItem(parent),
          mWorker(&UdfpsHbm::workerLoop, this) {}

    ~UdfpsHbm() override {
        detachWindow(mWindow.data());
        {
            std::unique_lock<std::mutex> lock(mMutex);
            mExit = true;
            mTargetPressed = false;
            ++mSeq;
            ++mMaskReqSeq;
            mStage = Stage::Idle;
            mCv.wait(lock, [this] { return mActiveRenderSlots == 0; });
        }
        mCv.notify_all();
        if (mWorker.joinable()) {
            mWorker.join();
        }
        writeSysfs(kHbmPath, "0");
        writeSysfs(kDimlayerPath, "0");
        writeSysfs(kFpPressPath, "0");
    }

    bool maskActive() const { return mGuiMaskActive; }
    qreal maskAlpha() const { return mGuiMaskAlpha; }

    Q_INVOKABLE void setPressed(bool pressed) {
        uint64_t hideSeq = 0;
        {
            std::lock_guard<std::mutex> lock(mMutex);
            if (mTargetPressed == pressed) {
                return;
            }
            mTargetPressed = pressed;
            ++mSeq;

            if (!pressed) {
                if (mStage == Stage::Active || (mStage == Stage::WaitOn && mGuiCommittedMask)) {
                    hideSeq = beginOffLocked();
                } else if (mStage == Stage::WaitOn) {
                    // Invalidate the queued show before it reaches the GUI.
                    ++mMaskReqSeq;
                    mStage = Stage::Disarm;
                    mDelayDisarm = false;
                }
            }
        }
        // Called by QML on the GUI thread. Emit outside the lock, in this
        // event turn, so the pressed icon and mask disappear together.
        if (hideSeq) {
            applyMaskOnGui(false, hideSeq, -1.0);
        }
        mCv.notify_all();
    }

signals:
    void maskActiveChanged();
    void maskAlphaChanged();

protected:
    void itemChange(ItemChange change, const ItemChangeData &value) override {
        QQuickItem::itemChange(change, value);
        if (change == ItemSceneChange && mWindow.data() != value.window) {
            detachWindow(mWindow.data());
            attachWindow(value.window);
        }
    }

private slots:
    void onAfterSynchronizing() {
        std::lock_guard<std::mutex> lock(mMutex);
        if (mExit || mGuiCommittedSeq != mMaskReqSeq) {
            return;
        }
        mSynced = (mStage == Stage::WaitOn && mGuiCommittedMask) ||
                  (mStage == Stage::WaitOff && !mGuiCommittedMask);
    }

    void onAfterRendering() {
        bool enable;
        uint64_t actionSeq;
        {
            std::lock_guard<std::mutex> lock(mMutex);
            enable = mStage == Stage::WaitOn && mTargetPressed && mSeq == mStageSeq;
            if (mExit || !mSynced || (!enable && mStage != Stage::WaitOff)) {
                return;
            }
            actionSeq = mSeq;
            mSynced = false;
            ++mActiveRenderSlots;
        }
        // On this driver hbm=0 closes the rectangular exclusion while
        // dimlayer_hbm=1 keeps the rest of the panel at its current brightness.
        // Waiting for frameSwapped here exposes a bright square on release.
        writeSysfs(kHbmPath, enable ? "1" : "0");
        {
            std::lock_guard<std::mutex> lock(mMutex);
            // A release during the sysfs write already requested the clean
            // frame. Never replace that request with a stale enable.
            if (!enable && mStage == Stage::WaitOff) {
                mStage = Stage::WaitSwap;
            } else if (enable && !mExit && mTargetPressed && mSeq == actionSeq) {
                mStage = Stage::Active;
            }
            --mActiveRenderSlots;
        }
        mCv.notify_all();
    }

    void onFrameSwapped() {
        {
            std::lock_guard<std::mutex> lock(mMutex);
            if (mExit || mStage != Stage::WaitSwap) {
                return;
            }
            // The worker drops dimlayer_hbm and forces the final DRM commit
            // with notify_fppress=0, even if Qt has no more frames to draw.
            mStage = Stage::Disarm;
            mDelayDisarm = true;
            mStageSince = std::chrono::steady_clock::now();
        }
        mCv.notify_all();
    }

private:
    enum class Stage { Idle, Arming, WaitOn, Active, WaitOff, WaitSwap, Disarm };

    static bool isWaitingOnFrame(Stage s) {
        return s == Stage::WaitOn || s == Stage::WaitOff || s == Stage::WaitSwap;
    }

    void attachWindow(QQuickWindow *win) {
        mWindow = win;
        if (!win) {
            return;
        }
        connect(win, &QQuickWindow::afterSynchronizing, this, &UdfpsHbm::onAfterSynchronizing, Qt::DirectConnection);
        connect(win, &QQuickWindow::afterRendering, this, &UdfpsHbm::onAfterRendering, Qt::DirectConnection);
        connect(win, &QQuickWindow::frameSwapped, this, &UdfpsHbm::onFrameSwapped, Qt::DirectConnection);
    }

    void detachWindow(QQuickWindow *win) {
        if (win) {
            disconnect(win, &QQuickWindow::afterSynchronizing, this, &UdfpsHbm::onAfterSynchronizing);
            disconnect(win, &QQuickWindow::afterRendering, this, &UdfpsHbm::onAfterRendering);
            disconnect(win, &QQuickWindow::frameSwapped, this, &UdfpsHbm::onFrameSwapped);
        }
        mWindow.clear();
    }

    uint64_t beginOffLocked() {
        mStage = Stage::WaitOff;
        mSynced = false;
        mStageSeq = mSeq;
        mStageSince = std::chrono::steady_clock::now();
        return ++mMaskReqSeq;
    }

    void postMask(bool active, uint64_t reqSeq, qreal alpha = -1.0) {
        QMetaObject::invokeMethod(
            this, "applyMaskOnGui", Qt::QueuedConnection,
            Q_ARG(bool, active),
            Q_ARG(qulonglong, static_cast<qulonglong>(reqSeq)),
            Q_ARG(qreal, alpha));
    }

    Q_INVOKABLE void applyMaskOnGui(bool active, qulonglong reqSeq, qreal alpha) {
        bool emitMask = false;
        bool emitAlpha = false;
        QQuickWindow *win = nullptr;
        {
            std::lock_guard<std::mutex> lock(mMutex);
            if (static_cast<uint64_t>(reqSeq) != mMaskReqSeq) {
                return;
            }
            if (alpha > 0.0 && alpha != mGuiMaskAlpha) {
                mGuiMaskAlpha = alpha;
                emitAlpha = true;
            }
            if (mGuiMaskActive != active) {
                mGuiMaskActive = active;
                emitMask = true;
            }
            mGuiCommittedMask = active;
            mGuiCommittedSeq = static_cast<uint64_t>(reqSeq);
            win = mWindow.data();
        }
        if (emitAlpha) {
            emit maskAlphaChanged();
        }
        if (emitMask) {
            emit maskActiveChanged();
        }
        if (win) {
            win->update();
        }
    }

    void workerLoop() {
        while (true) {
            enum class Job { Arm, Disarm, ForceOff };
            Job job = Job::Disarm;
            uint64_t seq = 0;

            {
                std::unique_lock<std::mutex> lock(mMutex);
                while (!mExit) {
                    if (mStage == Stage::Idle && mTargetPressed) {
                        mStage = Stage::Arming;
                        mStageSeq = mSeq;
                        job = Job::Arm;
                        seq = mSeq;
                        break;
                    }
                    if (mStage == Stage::Disarm) {
                        if (!mDelayDisarm || mTargetPressed ||
                            mCv.wait_until(lock, mStageSince + std::chrono::milliseconds(kDisarmCommitDelayMs)) == std::cv_status::timeout) {
                            job = Job::Disarm;
                            break;
                        }
                        continue;
                    }
                    if (isWaitingOnFrame(mStage) && !mActiveRenderSlots) {
                        if (mCv.wait_until(lock, mStageSince + std::chrono::milliseconds(kFrameWaitTimeoutMs)) == std::cv_status::timeout) {
                            job = Job::ForceOff;
                            break;
                        }
                        continue;
                    }
                    mCv.wait(lock);
                }
                if (mExit) {
                    return;
                }
            }

            if (job == Job::Arm) {
                writeSysfs(kDimlayerPath, "1");
                writeSysfs(kFpPressPath, "1");
                const int rawAlpha = readSysfsInt(kDimAlphaPath);
                const qreal alpha = (rawAlpha > 0 && rawAlpha <= 255) ? rawAlpha / 255.0 : -1.0;

                bool cancelled = false;
                uint64_t reqSeq = 0;
                {
                    std::lock_guard<std::mutex> lock(mMutex);
                    cancelled = mExit || !mTargetPressed || mSeq != seq;
                    if (cancelled) {
                        mStage = Stage::Disarm;
                        mDelayDisarm = false;
                    } else {
                        mStage = Stage::WaitOn;
                        mSynced = false;
                        mStageSeq = seq;
                        mStageSince = std::chrono::steady_clock::now();
                        reqSeq = ++mMaskReqSeq;
                    }
                }
                if (cancelled) {
                    writeSysfs(kDimlayerPath, "0");
                    writeSysfs(kFpPressPath, "0");
                    std::lock_guard<std::mutex> lock(mMutex);
                    mStage = Stage::Idle;
                } else {
                    postMask(true, reqSeq, alpha);
                    mCv.notify_all();
                }
            } else if (job == Job::Disarm) {
                writeSysfs(kDimlayerPath, "0");
                writeSysfs(kFpPressPath, "0");
                std::lock_guard<std::mutex> lock(mMutex);
                mDelayDisarm = false;
                mStage = Stage::Idle;
            } else {
                uint64_t reqSeq = 0;
                {
                    std::lock_guard<std::mutex> lock(mMutex);
                    // The GUI or render thread may have advanced while
                    // the worker dropped its lock after the timeout.
                    if (!isWaitingOnFrame(mStage) || mActiveRenderSlots ||
                        std::chrono::steady_clock::now() < mStageSince + std::chrono::milliseconds(kFrameWaitTimeoutMs)) {
                        continue;
                    }
                    if (mStage == Stage::WaitOn) {
                        mTargetPressed = false;
                    }
                    mSynced = false;
                    mStage = Stage::Disarm;
                    mDelayDisarm = true;
                    mStageSince = std::chrono::steady_clock::now();
                    reqSeq = ++mMaskReqSeq;
                }
                postMask(false, reqSeq);
                writeSysfs(kHbmPath, "0");
                writeSysfs(kDimlayerPath, "0");
                std::lock_guard<std::mutex> lock(mMutex);
                mStageSince = std::chrono::steady_clock::now();
            }
        }
    }

    std::mutex mMutex;
    std::condition_variable mCv;
    QPointer<QQuickWindow> mWindow;
    bool mExit = false;
    bool mTargetPressed = false;
    int mActiveRenderSlots = 0;
    bool mSynced = false;
    bool mDelayDisarm = false;
    bool mGuiMaskActive = false;
    qreal mGuiMaskAlpha = kDefaultMaskAlpha;
    bool mGuiCommittedMask = false;
    uint64_t mGuiCommittedSeq = 0;
    uint64_t mSeq = 0;
    uint64_t mStageSeq = 0;
    uint64_t mMaskReqSeq = 0;
    Stage mStage = Stage::Idle;
    std::chrono::steady_clock::time_point mStageSince{};
    std::thread mWorker;
};

class Sm7125UdfpsPlugin : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID "org.qt-project.Qt.QQmlExtensionInterface")
public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<UdfpsHbm>(uri, 1, 0, "UdfpsHbm");
    }
};

} // namespace

#include "sm7125udfps_plugin.moc"
