#include "screen_gl_renderer.hpp"

#include <GLES2/gl2ext.h>
#include <android/log.h>

#include <cstddef>

namespace shin::screencodec {
namespace {

constexpr const char *kLogTag = "ShinScreenGL";

constexpr const char *kCompositeVertexShader = R"(#version 300 es
precision highp float;
out vec2 vViewNorm;
void main() {
  // Top-left origin normalized view coordinates: (0,0) top-left, (1,1) bottom-right.
  vec2 corner = vec2(float(gl_VertexID & 1), float((gl_VertexID >> 1) & 1));
  gl_Position = vec4(corner.x * 2.0 - 1.0, 1.0 - corner.y * 2.0, 0.0, 1.0);
  vViewNorm = corner;
}
)";

constexpr const char *kCompositeFragmentShader = R"(#version 300 es
#extension GL_OES_EGL_image_external_essl3 : require
precision mediump float;

in vec2 vViewNorm;

uniform mat4 uTexMatrix;
uniform samplerExternalOES uVideoTex;
uniform sampler2D uCursorTex;
uniform int uHasVideoFrame;
uniform vec4 uFrameRectNorm;
uniform int uCursorVisible;
uniform vec4 uCursorRectNorm;

out vec4 outColor;

void main() {
  vec4 color = vec4(0.0, 0.0, 0.0, 1.0);

  if (uHasVideoFrame != 0 && uFrameRectNorm.z > 0.0 && uFrameRectNorm.w > 0.0) {
    vec2 frameUv = (vViewNorm - uFrameRectNorm.xy) / uFrameRectNorm.zw;
    if (frameUv.x >= 0.0 && frameUv.x <= 1.0 && frameUv.y >= 0.0 && frameUv.y <= 1.0) {
      // SurfaceTexture.getTransformMatrix expects OpenGL bottom-left (s, t) coordinates.
      vec2 glTexCoord = vec2(frameUv.x, 1.0 - frameUv.y);
      vec2 oesUv = (uTexMatrix * vec4(glTexCoord, 0.0, 1.0)).xy;
      color = vec4(texture(uVideoTex, oesUv).rgb, 1.0);
    }
  }

  if (uCursorVisible != 0 && uCursorRectNorm.z > 0.0 && uCursorRectNorm.w > 0.0) {
    vec2 curUv = (vViewNorm - uCursorRectNorm.xy) / uCursorRectNorm.zw;
    if (curUv.x >= 0.0 && curUv.x <= 1.0 && curUv.y >= 0.0 && curUv.y <= 1.0) {
      vec4 cur = texture(uCursorTex, curUv);
      color.rgb = mix(color.rgb, cur.rgb, cur.a);
    }
  }

  outColor = color;
}
)";

GLuint compileShader(GLenum type, const char *src) {
  GLuint shader = glCreateShader(type);
  if (shader == 0) {
    return 0;
  }
  glShaderSource(shader, 1, &src, nullptr);
  glCompileShader(shader);
  GLint compiled = 0;
  glGetShaderiv(shader, GL_COMPILE_STATUS, &compiled);
  if (compiled != GL_TRUE) {
    char log[512];
    glGetShaderInfoLog(shader, sizeof(log), nullptr, log);
    __android_log_print(ANDROID_LOG_ERROR, kLogTag, "Shader compile failed: %s", log);
    glDeleteShader(shader);
    return 0;
  }
  return shader;
}

GLuint linkProgram(const char *vs_src, const char *fs_src) {
  GLuint vs = compileShader(GL_VERTEX_SHADER, vs_src);
  GLuint fs = compileShader(GL_FRAGMENT_SHADER, fs_src);
  if (vs == 0 || fs == 0) {
    if (vs != 0) glDeleteShader(vs);
    if (fs != 0) glDeleteShader(fs);
    return 0;
  }
  GLuint prog = glCreateProgram();
  if (prog == 0) {
    glDeleteShader(vs);
    glDeleteShader(fs);
    return 0;
  }
  glAttachShader(prog, vs);
  glAttachShader(prog, fs);
  glLinkProgram(prog);
  glDeleteShader(vs);
  glDeleteShader(fs);

  GLint linked = 0;
  glGetProgramiv(prog, GL_LINK_STATUS, &linked);
  if (linked != GL_TRUE) {
    char log[512];
    glGetProgramInfoLog(prog, sizeof(log), nullptr, log);
    __android_log_print(ANDROID_LOG_ERROR, kLogTag, "Program link failed: %s", log);
    glDeleteProgram(prog);
    return 0;
  }
  return prog;
}

}  // namespace

ScreenGlRenderer::~ScreenGlRenderer() { destroyAll(); }

bool ScreenGlRenderer::initEglContext() {
  if (egl_display_ != EGL_NO_DISPLAY && egl_context_ != EGL_NO_CONTEXT) {
    return true;
  }
  egl_display_ = eglGetDisplay(EGL_DEFAULT_DISPLAY);
  if (egl_display_ == EGL_NO_DISPLAY) {
    return false;
  }
  EGLint major = 0;
  EGLint minor = 0;
  if (!eglInitialize(egl_display_, &major, &minor)) {
    egl_display_ = EGL_NO_DISPLAY;
    return false;
  }

  const EGLint config_attribs[] = {
      EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT,
      EGL_SURFACE_TYPE, EGL_WINDOW_BIT,
      EGL_RED_SIZE, 8,
      EGL_GREEN_SIZE, 8,
      EGL_BLUE_SIZE, 8,
      EGL_ALPHA_SIZE, 8,
      EGL_NONE,
  };
  EGLint num_configs = 0;
  if (!eglChooseConfig(egl_display_, config_attribs, &egl_config_, 1, &num_configs) ||
      num_configs < 1) {
    egl_display_ = EGL_NO_DISPLAY;
    return false;
  }

  const EGLint context_attribs[] = {
      EGL_CONTEXT_CLIENT_VERSION, 3,
      EGL_NONE,
  };
  egl_context_ = eglCreateContext(egl_display_, egl_config_, EGL_NO_CONTEXT, context_attribs);
  if (egl_context_ == EGL_NO_CONTEXT) {
    egl_display_ = EGL_NO_DISPLAY;
    return false;
  }
  return true;
}

uint32_t ScreenGlRenderer::createOesTexture() {
  GLuint tex = 0;
  glGenTextures(1, &tex);
  if (tex == 0) {
    return 0;
  }
  glBindTexture(GL_TEXTURE_EXTERNAL_OES, tex);
  glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
  glTexParameteri(GL_TEXTURE_EXTERNAL_OES, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
  glBindTexture(GL_TEXTURE_EXTERNAL_OES, 0);
  return static_cast<uint32_t>(tex);
}

bool ScreenGlRenderer::initGlResources() {
  program_ = linkProgram(kCompositeVertexShader, kCompositeFragmentShader);
  if (program_ == 0) {
    destroyGlResources();
    return false;
  }

  u_tex_matrix_loc_ = glGetUniformLocation(program_, "uTexMatrix");
  u_video_tex_loc_ = glGetUniformLocation(program_, "uVideoTex");
  u_cursor_tex_loc_ = glGetUniformLocation(program_, "uCursorTex");
  u_has_video_frame_loc_ = glGetUniformLocation(program_, "uHasVideoFrame");
  u_frame_rect_loc_ = glGetUniformLocation(program_, "uFrameRectNorm");
  u_cursor_visible_loc_ = glGetUniformLocation(program_, "uCursorVisible");
  u_cursor_rect_loc_ = glGetUniformLocation(program_, "uCursorRectNorm");

  glGenVertexArrays(1, &vao_);
  glGenTextures(1, &cursor_tex_id_);
  if (vao_ == 0 || cursor_tex_id_ == 0) {
    destroyGlResources();
    return false;
  }

  // Initialize cursor texture with a 1x1 transparent RGBA8 pixel so sampler unit 1 is complete.
  const uint8_t transparent_pixel[4] = {0, 0, 0, 0};
  glBindTexture(GL_TEXTURE_2D, cursor_tex_id_);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
  glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
  glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
  glTexImage2D(
      GL_TEXTURE_2D, 0, GL_RGBA8, 1, 1, 0, GL_RGBA, GL_UNSIGNED_BYTE, transparent_pixel);
  glBindTexture(GL_TEXTURE_2D, 0);

  cursor_has_texture_ = false;
  gl_initialized_ = true;
  drainGlErrors();
  return true;
}

void ScreenGlRenderer::resetGlHandles() {
  program_ = 0;
  vao_ = 0;
  oes_tex_id_ = 0;
  cursor_tex_id_ = 0;
  u_tex_matrix_loc_ = -1;
  u_video_tex_loc_ = -1;
  u_cursor_tex_loc_ = -1;
  u_has_video_frame_loc_ = -1;
  u_frame_rect_loc_ = -1;
  u_cursor_visible_loc_ = -1;
  u_cursor_rect_loc_ = -1;
  cursor_has_texture_ = false;
  gl_initialized_ = false;
}

void ScreenGlRenderer::destroyGlResources() {
  if (program_ != 0) glDeleteProgram(program_);
  if (vao_ != 0) glDeleteVertexArrays(1, &vao_);
  if (oes_tex_id_ != 0) glDeleteTextures(1, &oes_tex_id_);
  if (cursor_tex_id_ != 0) glDeleteTextures(1, &cursor_tex_id_);
  resetGlHandles();
}

uint32_t ScreenGlRenderer::attachWindow(ANativeWindow *window, int32_t width, int32_t height) {
  detachWindow();
  if (window == nullptr) {
    return 0;
  }
  if (!initEglContext()) {
    return 0;
  }

  EGLint format = 0;
  eglGetConfigAttrib(egl_display_, egl_config_, EGL_NATIVE_VISUAL_ID, &format);
  ANativeWindow_setBuffersGeometry(window, 0, 0, format);

  egl_surface_ = eglCreateWindowSurface(egl_display_, egl_config_, window, nullptr);
  if (egl_surface_ == EGL_NO_SURFACE) {
    return 0;
  }
  ANativeWindow_acquire(window);
  window_ = window;

  if (!eglMakeCurrent(egl_display_, egl_surface_, egl_surface_, egl_context_)) {
    detachWindow();
    return 0;
  }
  eglSwapInterval(egl_display_, 1);

  surface_width_ = width > 0 ? width : ANativeWindow_getWidth(window);
  surface_height_ = height > 0 ? height : ANativeWindow_getHeight(window);

  if (!gl_initialized_ && !initGlResources()) {
    detachWindow();
    return 0;
  }

  if (oes_tex_id_ == 0) {
    oes_tex_id_ = createOesTexture();
    if (oes_tex_id_ == 0) {
      detachWindow();
      return 0;
    }
  }
  drainGlErrors();
  return static_cast<uint32_t>(oes_tex_id_);
}

void ScreenGlRenderer::resizeSurface(int32_t width, int32_t height) {
  if (width > 0) surface_width_ = width;
  if (height > 0) surface_height_ = height;
}

void ScreenGlRenderer::detachWindow() {
  if (egl_display_ != EGL_NO_DISPLAY) {
    if (egl_context_ != EGL_NO_CONTEXT && egl_surface_ != EGL_NO_SURFACE && oes_tex_id_ != 0) {
      if (eglMakeCurrent(egl_display_, egl_surface_, egl_surface_, egl_context_)) {
        glDeleteTextures(1, &oes_tex_id_);
      }
      oes_tex_id_ = 0;
    } else {
      oes_tex_id_ = 0;
    }
    eglMakeCurrent(egl_display_, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    if (egl_surface_ != EGL_NO_SURFACE) {
      eglDestroySurface(egl_display_, egl_surface_);
      egl_surface_ = EGL_NO_SURFACE;
    }
  } else {
    oes_tex_id_ = 0;
  }

  if (window_ != nullptr) {
    ANativeWindow_release(window_);
    window_ = nullptr;
  }
  surface_width_ = 0;
  surface_height_ = 0;
}

void ScreenGlRenderer::destroyAll() {
  if (egl_display_ != EGL_NO_DISPLAY && egl_context_ != EGL_NO_CONTEXT &&
      egl_surface_ != EGL_NO_SURFACE &&
      eglMakeCurrent(egl_display_, egl_surface_, egl_surface_, egl_context_)) {
    destroyGlResources();
  } else {
    // Surface may already be detached; reset tracked GL handles unconditionally without GL calls.
    resetGlHandles();
  }

  detachWindow();

  if (egl_display_ != EGL_NO_DISPLAY) {
    if (egl_context_ != EGL_NO_CONTEXT) {
      eglDestroyContext(egl_display_, egl_context_);
      egl_context_ = EGL_NO_CONTEXT;
    }
    // Never call eglTerminate() on process-shared EGL_DEFAULT_DISPLAY.
    egl_display_ = EGL_NO_DISPLAY;
  }
  egl_config_ = nullptr;
}

bool ScreenGlRenderer::updateCursorTexture(
    const uint8_t *rgba_pixels, int32_t width, int32_t height) {
  if (rgba_pixels == nullptr || width <= 0 || height <= 0) {
    cursor_has_texture_ = false;
    return true;
  }
  if (!hasSurface() || !gl_initialized_ || cursor_tex_id_ == 0) {
    return false;
  }
  if (!eglMakeCurrent(egl_display_, egl_surface_, egl_surface_, egl_context_)) {
    return false;
  }

  glBindTexture(GL_TEXTURE_2D, cursor_tex_id_);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
  glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
  glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
  glTexImage2D(
      GL_TEXTURE_2D, 0, GL_RGBA8, width, height, 0, GL_RGBA, GL_UNSIGNED_BYTE, rgba_pixels);
  glBindTexture(GL_TEXTURE_2D, 0);

  cursor_has_texture_ = true;
  drainGlErrors();
  return true;
}

bool ScreenGlRenderer::renderFrame(
    const float tex_matrix[16],
    bool has_video_frame,
    const RectNorm &frame_rect,
    bool cursor_visible,
    const RectNorm &cursor_rect) {
  if (!hasSurface() || !gl_initialized_ || surface_width_ <= 0 || surface_height_ <= 0) {
    return false;
  }
  if (!eglMakeCurrent(egl_display_, egl_surface_, egl_surface_, egl_context_)) {
    return false;
  }

  glViewport(0, 0, surface_width_, surface_height_);
  glDisable(GL_BLEND);
  glDisable(GL_DEPTH_TEST);
  glDisable(GL_CULL_FACE);

  glUseProgram(program_);

  glActiveTexture(GL_TEXTURE0);
  glBindTexture(GL_TEXTURE_EXTERNAL_OES, oes_tex_id_);
  glUniform1i(u_video_tex_loc_, 0);

  glActiveTexture(GL_TEXTURE1);
  glBindTexture(GL_TEXTURE_2D, cursor_tex_id_);
  glUniform1i(u_cursor_tex_loc_, 1);

  static constexpr float kIdentity[16] = {
      1.0f, 0.0f, 0.0f, 0.0f,
      0.0f, 1.0f, 0.0f, 0.0f,
      0.0f, 0.0f, 1.0f, 0.0f,
      0.0f, 0.0f, 0.0f, 1.0f,
  };
  glUniformMatrix4fv(u_tex_matrix_loc_, 1, GL_FALSE, tex_matrix != nullptr ? tex_matrix : kIdentity);
  glUniform1i(u_has_video_frame_loc_, (has_video_frame && oes_tex_id_ != 0) ? 1 : 0);
  glUniform4f(u_frame_rect_loc_, frame_rect.x, frame_rect.y, frame_rect.w, frame_rect.h);
  glUniform1i(u_cursor_visible_loc_, (cursor_visible && cursor_has_texture_) ? 1 : 0);
  glUniform4f(u_cursor_rect_loc_, cursor_rect.x, cursor_rect.y, cursor_rect.w, cursor_rect.h);

  glBindVertexArray(vao_);
  glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
  glBindVertexArray(0);

  glActiveTexture(GL_TEXTURE1);
  glBindTexture(GL_TEXTURE_2D, 0);
  glActiveTexture(GL_TEXTURE0);
  glBindTexture(GL_TEXTURE_EXTERNAL_OES, 0);

  drainGlErrors();

  const EGLBoolean swapped = eglSwapBuffers(egl_display_, egl_surface_);
  if (swapped == EGL_TRUE) {
    frames_rendered_.fetch_add(1, std::memory_order_relaxed);
    return true;
  }
  return false;
}

void ScreenGlRenderer::drainGlErrors() {
  GLenum err = GL_NO_ERROR;
  while ((err = glGetError()) != GL_NO_ERROR) {
    gl_error_count_.fetch_add(1, std::memory_order_relaxed);
    __android_log_print(ANDROID_LOG_ERROR, kLogTag, "GL error: 0x%x", err);
  }
}

}  // namespace shin::screencodec
