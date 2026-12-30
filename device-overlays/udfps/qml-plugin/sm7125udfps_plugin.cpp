#include <QQmlExtensionPlugin>
#include <QObject>
#include <QtQml>

#include <condition_variable>
#include <cstdint>
#include <fcntl.h>
#include <mutex>
#include <thread>
#include <unistd.h>

namespace {

constexpr const char *kDimlayerPath = "/sys/kernel/oppo_display/dimlayer_hbm";
constexpr const char *kFpPressPath = "/sys/kernel/oppo_display/notify_fppress";
constexpr const char *kHbmPath = "/sys/kernel/oppo_display/hbm";

void writeSysfs(const char *path, const char *value) {
    const int fd = ::open(path, O_WRONLY | O_CLOEXEC);
    if (fd >= 0) {
        const ssize_t n = ::write(fd, value, 1);
        (void)n;
        ::close(fd);
    }
}

class UdfpsHbm : public QObject {
    Q_OBJECT
public:
    explicit UdfpsHbm(QObject *parent = nullptr)
        : QObject(parent),
          mWorker(&UdfpsHbm::workerLoop, this) {}

    ~UdfpsHbm() override {
        {
            std::lock_guard<std::mutex> lock(mMutex);
            mExit = true;
            mTargetPressed = false;
            ++mSeq;
        }
        mCv.notify_one();
        if (mWorker.joinable()) {
            mWorker.join();
        }
        writeSysfs(kHbmPath, "0");
        writeSysfs(kDimlayerPath, "0");
        writeSysfs(kFpPressPath, "0");
    }

    Q_INVOKABLE void setPressed(bool pressed) {
        {
            std::lock_guard<std::mutex> lock(mMutex);
            if (mTargetPressed == pressed) {
                return;
            }
            mTargetPressed = pressed;
            ++mSeq;
        }
        mCv.notify_one();
    }

private:
    void workerLoop() {
        while (true) {
            bool want = false;
            uint64_t seq = 0;
            {
                std::unique_lock<std::mutex> lock(mMutex);
                mCv.wait(lock, [this]() {
                    return mExit || mAppliedPressed != mTargetPressed;
                });
                if (mExit) {
                    return;
                }
                want = mTargetPressed;
                seq = mSeq;
            }

            if (want) {
                // Keep dimlayer_hbm and notify_fppress active before hbm=1 so the
                // kernel exclusive cutout stays armed (never full-display HBM).
                writeSysfs(kDimlayerPath, "1");
                writeSysfs(kFpPressPath, "1");

                bool cancelled = false;
                {
                    std::lock_guard<std::mutex> lock(mMutex);
                    cancelled = mExit || !mTargetPressed || mSeq != seq;
                    if (!cancelled) {
                        mAppliedPressed = true;
                    }
                }
                if (cancelled) {
                    writeSysfs(kDimlayerPath, "0");
                    writeSysfs(kFpPressPath, "0");
                    continue;
                }
                writeSysfs(kHbmPath, "1");
            } else {
                // Clear hbm and dimlayer_hbm BEFORE notify_fppress=0 so the atomic
                // commit inside notify_fppress sees dimlayer_hbm=0 and immediately
                // exits OnscreenFingerprint mode (DSI_CMD_HBM_OFF in ~30 ms).
                writeSysfs(kHbmPath, "0");
                writeSysfs(kDimlayerPath, "0");
                writeSysfs(kFpPressPath, "0");
                std::lock_guard<std::mutex> lock(mMutex);
                mAppliedPressed = false;
            }
        }
    }

    std::mutex mMutex;
    std::condition_variable mCv;
    bool mExit = false;
    bool mTargetPressed = false;
    bool mAppliedPressed = false;
    uint64_t mSeq = 0;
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
