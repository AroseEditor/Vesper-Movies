#ifndef VYSE_LINUX_MPV_PLANE_RENDER_EXECUTOR_H_
#define VYSE_LINUX_MPV_PLANE_RENDER_EXECUTOR_H_

#include <glib.h>

#include <condition_variable>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <thread>
#include <utility>

namespace mpv {

class PlaneRenderExecutor {
 public:
  using Job = std::function<bool()>;
  using Completion = std::function<void(bool)>;

  PlaneRenderExecutor();
  ~PlaneRenderExecutor();

  PlaneRenderExecutor(const PlaneRenderExecutor&) = delete;
  PlaneRenderExecutor& operator=(const PlaneRenderExecutor&) = delete;

  bool Post(Job job, Completion completion);

  bool ShutdownAndJoin(unsigned int timeout_ms);

 private:
  struct Shared {
    ~Shared();

    GMainContext* completion_context = nullptr;
    std::mutex mutex;
    std::condition_variable wake;
    std::condition_variable idle;
    std::deque<std::pair<Job, Completion>> jobs;
    bool running_job = false;
    bool quitting = false;
  };

  static void Run(const std::shared_ptr<Shared>& shared);

  std::shared_ptr<Shared> shared_;
  std::thread thread_;
  bool abandoned_ = false;
};

}

#endif
