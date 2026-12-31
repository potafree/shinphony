#pragma once

#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <android/native_window.h>

#include <atomic>
#include <cstdint>

namespace shin::screencodec {

struct RectNorm {
  float x = 0.0f;
  float y = 0.0f;
  float w = 1.0f;
  float h = 1.0f;
};

/**
 * Single-pass GLES 3.0 OES composite renderer.
 *
 * All EGL/GL methods MUST be invoked sequentially on the owning EGL HandlerThread.
 * Telemetry counters are lock-free atomics safe to read from any thread.
 */
class ScreenGlRenderer {
 public:
  ScreenGlRenderer() = default;
  ~ScreenGlRenderer();

  ScreenGlRenderer(const ScreenGlRenderer &) = delete;
  ScreenGlRenderer &operator=(const ScreenGlRenderer &) = delete;

  // Attaches an ANativeWindow, creates EGL/GLES resources if needed, and returns
  // a freshly created GL_TEXTURE_EXTERNAL_OES texture ID (> 0) for SurfaceTexture.
  // Returns 0 on failure.
  uint32_t attachWindow(ANativeWindow *window, int32_t width, int32_t height);

  void resizeSurface(int32_t width, int32_t height);
  void detachWindow();
  void destroyAll();

  bool updateCursorTexture(const uint8_t *rgba_pixels, int32_t width, int32_t height);

  bool renderFrame(
      const float tex_matrix[16],
      bool has_video_frame,
      const RectNorm &frame_rect,
      bool cursor_visible,
      const RectNorm &cursor_rect);

  bool hasSurface() const {
    return egl_display_ != EGL_NO_DISPLAY && egl_surface_ != EGL_NO_SURFACE &&
           egl_context_ != EGL_NO_CONTEXT;
  }

  int64_t framesRendered() const {
    return frames_rendered_.load(std::memory_order_acquire);
  }

  int64_t glErrorCount() const {
    return gl_error_count_.load(std::memory_order_acquire);
  }

 private:
  bool initEglContext();
  bool initGlResources();
  uint32_t createOesTexture();
  void destroyGlResources();
  void resetGlHandles();
  void drainGlErrors();

  EGLDisplay egl_display_ = EGL_NO_DISPLAY;
  EGLConfig egl_config_ = nullptr;
  EGLContext egl_context_ = EGL_NO_CONTEXT;
  EGLSurface egl_surface_ = EGL_NO_SURFACE;
  ANativeWindow *window_ = nullptr;

  int32_t surface_width_ = 0;
  int32_t surface_height_ = 0;
  bool gl_initialized_ = false;
  bool cursor_has_texture_ = false;

  GLuint program_ = 0;
  GLuint vao_ = 0;
  GLuint oes_tex_id_ = 0;
  GLuint cursor_tex_id_ = 0;

  GLint u_tex_matrix_loc_ = -1;
  GLint u_video_tex_loc_ = -1;
  GLint u_cursor_tex_loc_ = -1;
  GLint u_has_video_frame_loc_ = -1;
  GLint u_frame_rect_loc_ = -1;
  GLint u_cursor_visible_loc_ = -1;
  GLint u_cursor_rect_loc_ = -1;

  std::atomic<int64_t> frames_rendered_{0};
  std::atomic<int64_t> gl_error_count_{0};
};

}  // namespace shin::screencodec
