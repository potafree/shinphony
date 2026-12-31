#include "render_thread.hpp"

#include <algorithm>
#include <climits>
#include <ctime>

namespace shin::terminalgl {

RenderThread::RenderThread(JavaVM *jvm, jobject rasterizer_global_ref, jmethodID rasterize_mid)
    : jvm_(jvm),
      rasterizer_ref_(rasterizer_global_ref),
      rasterize_mid_(rasterize_mid),
      last_activity_ms_(monotonicMs()) {}

RenderThread::~RenderThread() { stopAndJoin(); }

int64_t RenderThread::monotonicMs() {
  struct timespec ts{};
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return static_cast<int64_t>(ts.tv_sec) * 1000LL + static_cast<int64_t>(ts.tv_nsec) / 1000000LL;
}

int64_t RenderThread::monotonicNs() {
  struct timespec ts{};
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return static_cast<int64_t>(ts.tv_sec) * 1000000000LL + static_cast<int64_t>(ts.tv_nsec);
}

void RenderThread::start() {
  stop_requested_.store(false, std::memory_order_release);
  thread_ = std::thread(&RenderThread::threadMain, this);
}

void RenderThread::stopAndJoin() {
  stop_requested_.store(true, std::memory_order_release);
  wakeLooper();
  if (thread_.joinable()) {
    thread_.join();
  }
  // Release any unconsumed pending resources if start() was never reached.
  std::lock_guard<std::mutex> lock(state_mutex_);
  if (pending_window_ != nullptr) {
    ANativeWindow_release(pending_window_);
    pending_window_ = nullptr;
  }
  if (pending_session_ != nullptr) {
    shin_ghostty_session_release(pending_session_);
    pending_session_ = nullptr;
  }
  if (active_session_ != nullptr) {
    shin_ghostty_session_set_dirty_listener(active_session_, nullptr, nullptr);
    shin_ghostty_session_release(active_session_);
    active_session_ = nullptr;
  }
}

void RenderThread::wakeLooper() {
  std::lock_guard<std::mutex> lock(looper_mutex_);
  if (looper_ != nullptr) {
    ALooper_wake(looper_);
  }
}

void RenderThread::onSessionDirtyCallback(void *userdata) {
  auto *self = static_cast<RenderThread *>(userdata);
  if (self == nullptr) {
    return;
  }
  self->session_dirty_flag_.store(true, std::memory_order_release);
  self->wakeLooper();
}

void RenderThread::onVsyncCallback(int64_t /*frame_time_nanos*/, void *data) {
  auto *self = static_cast<RenderThread *>(data);
  if (self != nullptr) {
    self->handleVsyncOnRenderThread();
  }
}

void RenderThread::setSurface(ANativeWindow *window, int32_t width, int32_t height) {
  {
    std::lock_guard<std::mutex> lock(state_mutex_);
    if (pending_window_ != nullptr) {
      ANativeWindow_release(pending_window_);
      pending_window_ = nullptr;
    }
    if (window != nullptr) {
      ANativeWindow_acquire(window);
    }
    pending_window_ = window;
    pending_width_ = width;
    pending_height_ = height;
    surface_action_pending_ = true;
    surface_resize_pending_ = false;
    dirty_ = true;
    last_activity_ms_ = monotonicMs();
    cursor_drawn_ = true;
  }
  wakeLooper();
}

void RenderThread::resizeSurface(int32_t width, int32_t height) {
  {
    std::lock_guard<std::mutex> lock(state_mutex_);
    pending_width_ = width;
    pending_height_ = height;
    surface_resize_pending_ = true;
    dirty_ = true;
    last_activity_ms_ = monotonicMs();
    cursor_drawn_ = true;
  }
  wakeLooper();
}

void RenderThread::destroySurface() { setSurface(nullptr, 0, 0); }

void RenderThread::attachSession(ShinGhosttySession *retained_session) {
  {
    std::lock_guard<std::mutex> lock(state_mutex_);
    if (pending_session_ != nullptr) {
      shin_ghostty_session_release(pending_session_);
    }
    pending_session_ = retained_session;
    session_swap_pending_ = true;
    dirty_ = true;
    last_activity_ms_ = monotonicMs();
    cursor_drawn_ = true;
  }
  wakeLooper();
}

void RenderThread::setPalette(const TerminalPaletteNative &palette, bool invalidate_atlas) {
  {
    std::lock_guard<std::mutex> lock(state_mutex_);
    palette_ = palette;
    if (invalidate_atlas) {
      atlas_invalidate_pending_ = true;
    }
    dirty_ = true;
    last_activity_ms_ = monotonicMs();
    cursor_drawn_ = true;
  }
  wakeLooper();
}

void RenderThread::setSelection(const TerminalSelectionNative &selection) {
  {
    std::lock_guard<std::mutex> lock(state_mutex_);
    selection_ = selection;
    dirty_ = true;
    last_activity_ms_ = monotonicMs();
    cursor_drawn_ = true;
  }
  wakeLooper();
}

void RenderThread::setComposingRange(const ComposingRangeNative &composing) {
  {
    std::lock_guard<std::mutex> lock(state_mutex_);
    composing_ = composing;
    dirty_ = true;
    last_activity_ms_ = monotonicMs();
    cursor_drawn_ = true;
  }
  wakeLooper();
}

void RenderThread::setBlinkSettleMs(int64_t settle_ms) {
  {
    std::lock_guard<std::mutex> lock(state_mutex_);
    blink_settle_ms_ = std::max<int64_t>(0, settle_ms);
    if (blink_settle_ms_ > 0 && blink_half_period_ms_ > blink_settle_ms_ / 2) {
      blink_half_period_ms_ = std::max<int64_t>(50, blink_settle_ms_ / 3);
    } else if (blink_settle_ms_ >= 15000) {
      blink_half_period_ms_ = 530;
    }
  }
  wakeLooper();
}

void RenderThread::setMinFrameIntervalNs(int64_t min_frame_interval_ns) {
  {
    std::lock_guard<std::mutex> lock(state_mutex_);
    min_frame_interval_ns_ = std::max<int64_t>(0, min_frame_interval_ns);
  }
  wakeLooper();
}

void RenderThread::setPaused(bool paused) {
  {
    std::lock_guard<std::mutex> lock(state_mutex_);
    paused_ = paused;
    if (!paused_) {
      dirty_ = true;
      last_activity_ms_ = monotonicMs();
      cursor_drawn_ = true;
    }
  }
  wakeLooper();
}

void RenderThread::readStats(int64_t out_stats[5]) const {
  out_stats[0] = telemetry_.frames_rendered.load(std::memory_order_acquire);
  out_stats[1] = telemetry_.gl_error_count.load(std::memory_order_acquire);
  out_stats[2] = telemetry_.atlas_hits.load(std::memory_order_acquire);
  out_stats[3] = telemetry_.atlas_misses.load(std::memory_order_acquire);
  out_stats[4] = telemetry_.idle_callbacks_skipped.load(std::memory_order_acquire);
}

void RenderThread::processCommandsOnRenderThread(int64_t now_ms) {
  ANativeWindow *new_window = nullptr;
  int32_t new_w = 0;
  int32_t new_h = 0;
  bool do_surface = false;
  bool do_resize = false;
  bool do_swap_session = false;
  ShinGhosttySession *new_session = nullptr;
  bool do_invalidate_atlas = false;

  {
    std::lock_guard<std::mutex> lock(state_mutex_);
    if (surface_action_pending_) {
      new_window = pending_window_;
      pending_window_ = nullptr;
      new_w = pending_width_;
      new_h = pending_height_;
      surface_action_pending_ = false;
      do_surface = true;
    } else if (surface_resize_pending_) {
      new_w = pending_width_;
      new_h = pending_height_;
      surface_resize_pending_ = false;
      do_resize = true;
    }

    if (session_swap_pending_) {
      new_session = pending_session_;
      pending_session_ = nullptr;
      session_swap_pending_ = false;
      do_swap_session = true;
    }

    if (atlas_invalidate_pending_) {
      atlas_invalidate_pending_ = false;
      do_invalidate_atlas = true;
    }
  }

  if (do_surface) {
    (void)renderer_.setWindow(new_window, new_w, new_h);
    if (new_window != nullptr) {
      ANativeWindow_release(new_window);
    }
  } else if (do_resize) {
    renderer_.resizeSurface(new_w, new_h);
  }

  if (do_invalidate_atlas) {
    renderer_.invalidateAtlases();
  }

  if (do_swap_session) {
    if (active_session_ != nullptr) {
      shin_ghostty_session_set_dirty_listener(active_session_, nullptr, nullptr);
      shin_ghostty_session_release(active_session_);
    }
    active_session_ = new_session;
    if (active_session_ != nullptr) {
      shin_ghostty_session_set_dirty_listener(active_session_, onSessionDirtyCallback, this);
    }
  }

  if (session_dirty_flag_.exchange(false, std::memory_order_acq_rel)) {
    std::lock_guard<std::mutex> lock(state_mutex_);
    dirty_ = true;
    last_activity_ms_ = now_ms;
    cursor_drawn_ = true;
  }
}

void RenderThread::evaluateBlinkAndScheduleOnRenderThread(int64_t now_ms) {
  bool should_schedule_vsync = false;

  {
    std::lock_guard<std::mutex> lock(state_mutex_);
    const bool can_draw = renderer_.hasSurface() && !paused_;
    if (!can_draw) {
      return;
    }

    const bool blink_active = palette_.cursor_blink_enabled && !palette_.power_save_mode &&
                              cursor_visible_from_terminal_ && blink_settle_ms_ > 0;
    bool desired_cursor_drawn = true;
    if (blink_active) {
      const int64_t elapsed = std::max<int64_t>(0, now_ms - last_activity_ms_);
      if (elapsed < blink_settle_ms_) {
        const int64_t half_periods = elapsed / std::max<int64_t>(1, blink_half_period_ms_);
        desired_cursor_drawn = (half_periods % 2) == 0;
      } else {
        // #979 D2: settled steady-on after settle timeout.
        desired_cursor_drawn = true;
      }
    }

    if (desired_cursor_drawn != cursor_drawn_) {
      cursor_drawn_ = desired_cursor_drawn;
      dirty_ = true;
    }

    if (dirty_ && !vsync_pending_) {
      bool rate_capped = false;
      if (min_frame_interval_ns_ > 0 && last_frame_rendered_ns_ > 0) {
        const int64_t elapsed_ns = monotonicNs() - last_frame_rendered_ns_;
        if (elapsed_ns >= 0 && elapsed_ns < min_frame_interval_ns_) {
          rate_capped = true;
        }
      }
      if (!rate_capped) {
        vsync_pending_ = true;
        should_schedule_vsync = true;
      }
    }
  }

  if (should_schedule_vsync) {
    if (choreographer_ != nullptr) {
      AChoreographer_postFrameCallback64(choreographer_, onVsyncCallback, this);
    } else {
      handleVsyncOnRenderThread();
    }
  }
}

int32_t RenderThread::computePollTimeoutMs(int64_t now_ms) const {
  std::lock_guard<std::mutex> lock(state_mutex_);
  if (stop_requested_.load(std::memory_order_acquire) || !renderer_.hasSurface() || paused_ ||
      vsync_pending_) {
    return -1;
  }
  int64_t cap_wait_ms = -1;
  if (dirty_ && min_frame_interval_ns_ > 0 && last_frame_rendered_ns_ > 0) {
    const int64_t elapsed_ns = monotonicNs() - last_frame_rendered_ns_;
    const int64_t remaining_ns = min_frame_interval_ns_ - std::max<int64_t>(0, elapsed_ns);
    if (remaining_ns > 0) {
      cap_wait_ms = std::max<int64_t>(1, (remaining_ns + 999999LL) / 1000000LL);
    } else {
      cap_wait_ms = 0;
    }
  }
  const bool blink_active = palette_.cursor_blink_enabled && !palette_.power_save_mode &&
                            cursor_visible_from_terminal_ && blink_settle_ms_ > 0;
  int64_t blink_wait_ms = -1;
  if (blink_active) {
    const int64_t elapsed = std::max<int64_t>(0, now_ms - last_activity_ms_);
    if (elapsed < blink_settle_ms_) {
      const int64_t period = std::max<int64_t>(1, blink_half_period_ms_);
      const int64_t remaining_in_half = period - (elapsed % period);
      const int64_t remaining_to_settle = blink_settle_ms_ - elapsed;
      blink_wait_ms = std::max<int64_t>(1, std::min(remaining_in_half, remaining_to_settle));
    }
  }
  if (cap_wait_ms >= 0 && blink_wait_ms >= 0) {
    return static_cast<int32_t>(std::min<int64_t>(std::min(cap_wait_ms, blink_wait_ms), INT32_MAX));
  }
  if (cap_wait_ms >= 0) {
    return static_cast<int32_t>(std::min<int64_t>(cap_wait_ms, INT32_MAX));
  }
  if (blink_wait_ms >= 0) {
    return static_cast<int32_t>(std::min<int64_t>(blink_wait_ms, INT32_MAX));
  }
  return -1;
}

void RenderThread::handleVsyncOnRenderThread() {
  if (stop_requested_.load(std::memory_order_acquire)) {
    std::lock_guard<std::mutex> lock(state_mutex_);
    vsync_pending_ = false;
    return;
  }

  const int64_t now_ms = monotonicMs();
  processCommandsOnRenderThread(now_ms);

  TerminalPaletteNative palette_copy{};
  TerminalSelectionNative selection_copy{};
  ComposingRangeNative composing_copy{};
  bool draw_cursor = true;
  bool should_draw = false;

  {
    std::lock_guard<std::mutex> lock(state_mutex_);
    vsync_pending_ = false;
    if (!renderer_.hasSurface() || paused_ || !dirty_) {
      telemetry_.idle_callbacks_skipped.fetch_add(1, std::memory_order_relaxed);
      return;
    }
    dirty_ = false;
    palette_copy = palette_;
    selection_copy = selection_;
    composing_copy = composing_;
    draw_cursor = cursor_drawn_;
    should_draw = true;
  }

  if (should_draw) {
    bool term_cursor_visible = true;
    (void)renderer_.renderFrame(
        render_env_,
        rasterizer_ref_,
        rasterize_mid_,
        out_metrics_array_,
        active_session_,
        palette_copy,
        selection_copy,
        composing_copy,
        draw_cursor,
        telemetry_,
        &term_cursor_visible);
    std::lock_guard<std::mutex> lock(state_mutex_);
    cursor_visible_from_terminal_ = term_cursor_visible;
    last_frame_rendered_ns_ = monotonicNs();
  }
}

void RenderThread::threadMain() {
  if (jvm_ != nullptr && jvm_->AttachCurrentThread(&render_env_, nullptr) == JNI_OK) {
    jintArray local_arr = render_env_->NewIntArray(5);
    if (local_arr != nullptr && !render_env_->ExceptionCheck()) {
      out_metrics_array_ = static_cast<jintArray>(render_env_->NewGlobalRef(local_arr));
      render_env_->DeleteLocalRef(local_arr);
    }
  }

  ALooper *looper = ALooper_prepare(ALOOPER_PREPARE_ALLOW_NON_CALLBACKS);
  if (looper != nullptr) {
    ALooper_acquire(looper);
  }
  {
    std::lock_guard<std::mutex> lock(looper_mutex_);
    looper_ = looper;
  }
  choreographer_ = AChoreographer_getInstance();

  while (!stop_requested_.load(std::memory_order_acquire)) {
    const int64_t now_ms = monotonicMs();
    processCommandsOnRenderThread(now_ms);
    evaluateBlinkAndScheduleOnRenderThread(now_ms);
    const int32_t timeout_ms = computePollTimeoutMs(monotonicMs());
    if (stop_requested_.load(std::memory_order_acquire)) {
      break;
    }
    (void)ALooper_pollOnce(timeout_ms, nullptr, nullptr, nullptr);
  }

  if (active_session_ != nullptr) {
    shin_ghostty_session_set_dirty_listener(active_session_, nullptr, nullptr);
    shin_ghostty_session_release(active_session_);
    active_session_ = nullptr;
  }
  renderer_.destroyAll();

  {
    std::lock_guard<std::mutex> lock(looper_mutex_);
    looper_ = nullptr;
  }
  if (looper != nullptr) {
    ALooper_release(looper);
  }

  if (render_env_ != nullptr) {
    if (out_metrics_array_ != nullptr) {
      render_env_->DeleteGlobalRef(out_metrics_array_);
      out_metrics_array_ = nullptr;
    }
    if (rasterizer_ref_ != nullptr) {
      render_env_->DeleteGlobalRef(rasterizer_ref_);
      rasterizer_ref_ = nullptr;
    }
    if (jvm_ != nullptr) {
      jvm_->DetachCurrentThread();
    }
    render_env_ = nullptr;
  }
}

}  // namespace shin::terminalgl
