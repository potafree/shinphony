#pragma once

#include "gl_renderer.hpp"
#include "shin_ghostty_session.h"

#include <android/choreographer.h>
#include <android/looper.h>
#include <android/native_window.h>
#include <jni.h>

#include <atomic>
#include <cstdint>
#include <mutex>
#include <thread>

namespace shin::terminalgl {

class RenderThread {
 public:
  RenderThread(JavaVM *jvm, jobject rasterizer_global_ref, jmethodID rasterize_mid);
  ~RenderThread();

  RenderThread(const RenderThread &) = delete;
  RenderThread &operator=(const RenderThread &) = delete;

  void start();
  void stopAndJoin();

  void setSurface(ANativeWindow *window, int32_t width, int32_t height);
  void resizeSurface(int32_t width, int32_t height);
  void destroySurface();

  void attachSession(ShinGhosttySession *retained_session);
  void setPalette(const TerminalPaletteNative &palette, bool invalidate_atlas);
  void setSelection(const TerminalSelectionNative &selection);
  void setComposingRange(const ComposingRangeNative &composing);
  void setBlinkSettleMs(int64_t settle_ms);
  void setMinFrameIntervalNs(int64_t min_frame_interval_ns);
  void setPaused(bool paused);

  void readStats(int64_t out_stats[5]) const;

 private:
  static void onSessionDirtyCallback(void *userdata);
  static void onVsyncCallback(int64_t frame_time_nanos, void *data);
  static int64_t monotonicMs();
  static int64_t monotonicNs();

  void threadMain();
  void wakeLooper();
  void processCommandsOnRenderThread(int64_t now_ms);
  void evaluateBlinkAndScheduleOnRenderThread(int64_t now_ms);
  int32_t computePollTimeoutMs(int64_t now_ms) const;
  void handleVsyncOnRenderThread();

  JavaVM *jvm_ = nullptr;
  jobject rasterizer_ref_ = nullptr;
  jmethodID rasterize_mid_ = nullptr;
  jintArray out_metrics_array_ = nullptr;
  JNIEnv *render_env_ = nullptr;

  std::thread thread_;
  std::atomic<bool> stop_requested_{false};
  std::atomic<bool> session_dirty_flag_{false};

  // Leaf mutex protecting looper_ only (never nests with state_mutex_).
  mutable std::mutex looper_mutex_;
  ALooper *looper_ = nullptr;
  AChoreographer *choreographer_ = nullptr;

  mutable std::mutex state_mutex_;
  ANativeWindow *pending_window_ = nullptr;
  int32_t pending_width_ = 0;
  int32_t pending_height_ = 0;
  bool surface_action_pending_ = false;
  bool surface_resize_pending_ = false;

  ShinGhosttySession *pending_session_ = nullptr;
  bool session_swap_pending_ = false;
  ShinGhosttySession *active_session_ = nullptr;

  TerminalPaletteNative palette_{};
  TerminalSelectionNative selection_{};
  ComposingRangeNative composing_{};
  bool atlas_invalidate_pending_ = false;

  bool dirty_ = false;
  bool paused_ = false;
  bool vsync_pending_ = false;
  bool cursor_drawn_ = true;
  bool cursor_visible_from_terminal_ = true;
  int64_t last_activity_ms_ = 0;
  int64_t blink_settle_ms_ = 15000;
  int64_t blink_half_period_ms_ = 530;
  int64_t min_frame_interval_ns_ = 0;
  int64_t last_frame_rendered_ns_ = 0;

  GlRenderer renderer_;
  RenderTelemetry telemetry_;
};

}  // namespace shin::terminalgl
