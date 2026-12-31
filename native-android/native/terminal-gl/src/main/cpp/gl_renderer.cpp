#include "gl_renderer.hpp"

#include <android/bitmap.h>
#include <android/log.h>

#include <algorithm>
#include <cmath>
#include <cstring>

namespace shin::terminalgl {
namespace {

constexpr const char *kLogTag = "ShinTerminalGL";

constexpr const char *kQuadVertexShader = R"(#version 300 es
precision highp float;
layout(location = 0) in vec4 aRect;
layout(location = 1) in vec4 aColor;
uniform vec2 uViewport;
out vec4 vColor;
void main() {
  vec2 corner = vec2(float(gl_VertexID & 1), float((gl_VertexID >> 1) & 1));
  vec2 px = aRect.xy + corner * aRect.zw;
  vec2 ndc = vec2((px.x / uViewport.x) * 2.0 - 1.0, 1.0 - (px.y / uViewport.y) * 2.0);
  gl_Position = vec4(ndc, 0.0, 1.0);
  vColor = aColor;
}
)";

constexpr const char *kQuadFragmentShader = R"(#version 300 es
precision mediump float;
in vec4 vColor;
out vec4 outColor;
void main() {
  outColor = vColor;
}
)";

constexpr const char *kGlyphVertexShader = R"(#version 300 es
precision highp float;
layout(location = 0) in vec4 aRect;
layout(location = 1) in vec4 aUv;
layout(location = 2) in vec4 aColor;
uniform vec2 uViewport;
out vec2 vUv;
out vec4 vColor;
void main() {
  vec2 corner = vec2(float(gl_VertexID & 1), float((gl_VertexID >> 1) & 1));
  vec2 px = aRect.xy + corner * aRect.zw;
  vec2 ndc = vec2((px.x / uViewport.x) * 2.0 - 1.0, 1.0 - (px.y / uViewport.y) * 2.0);
  gl_Position = vec4(ndc, 0.0, 1.0);
  vUv = mix(aUv.xy, aUv.zw, corner);
  vColor = aColor;
}
)";

constexpr const char *kMonoGlyphFragmentShader = R"(#version 300 es
precision mediump float;
in vec2 vUv;
in vec4 vColor;
uniform sampler2D uAtlas;
out vec4 outColor;
void main() {
  float alpha = texture(uAtlas, vUv).r;
  outColor = vec4(vColor.rgb, vColor.a * alpha);
}
)";

constexpr const char *kColorGlyphFragmentShader = R"(#version 300 es
precision mediump float;
in vec2 vUv;
in vec4 vColor;
uniform sampler2D uAtlas;
out vec4 outColor;
void main() {
  vec4 texel = texture(uAtlas, vUv);
  outColor = vec4(texel.rgb * vColor.a, texel.a * vColor.a);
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

RgbaColor resolvePaletteIndex(
    uint8_t idx,
    const TerminalPaletteNative &palette,
    const GhosttyRenderStateColors &render_colors) {
  if (idx < 16) {
    const uint32_t argb = palette.ansi16_argb[idx];
    return {
        static_cast<float>((argb >> 16) & 0xFFu) / 255.0f,
        static_cast<float>((argb >> 8) & 0xFFu) / 255.0f,
        static_cast<float>(argb & 0xFFu) / 255.0f,
        1.0f,
    };
  }
  const GhosttyColorRgb c = render_colors.palette[idx];
  return {
      static_cast<float>(c.r) / 255.0f,
      static_cast<float>(c.g) / 255.0f,
      static_cast<float>(c.b) / 255.0f,
      1.0f,
  };
}

}  // namespace

GlRenderer::~GlRenderer() { destroyAll(); }

RgbaColor GlRenderer::argbToRgba(uint32_t argb) {
  return {
      static_cast<float>((argb >> 16) & 0xFFu) / 255.0f,
      static_cast<float>((argb >> 8) & 0xFFu) / 255.0f,
      static_cast<float>(argb & 0xFFu) / 255.0f,
      static_cast<float>((argb >> 24) & 0xFFu) / 255.0f,
  };
}

RgbaColor GlRenderer::rgbToRgba(GhosttyColorRgb rgb, float a) {
  return {
      static_cast<float>(rgb.r) / 255.0f,
      static_cast<float>(rgb.g) / 255.0f,
      static_cast<float>(rgb.b) / 255.0f,
      a,
  };
}

bool GlRenderer::isCellSelected(int32_t row, int32_t col, const TerminalSelectionNative &sel) {
  if (!sel.active) {
    return false;
  }
  int32_t r0 = sel.start_row;
  int32_t c0 = sel.start_col;
  int32_t r1 = sel.end_row;
  int32_t c1 = sel.end_col;

  if (sel.rectangular) {
    if (r0 > r1) std::swap(r0, r1);
    if (c0 > c1) std::swap(c0, c1);
    return row >= r0 && row <= r1 && col >= c0 && col <= c1;
  }

  if (r0 > r1 || (r0 == r1 && c0 > c1)) {
    std::swap(r0, r1);
    std::swap(c0, c1);
  }
  if (row < r0 || row > r1) {
    return false;
  }
  if (r0 == r1) {
    return col >= c0 && col <= c1;
  }
  if (row == r0) {
    return col >= c0;
  }
  if (row == r1) {
    return col <= c1;
  }
  return true;
}

bool GlRenderer::initEglContext() {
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
    return false;
  }

  const EGLint context_attribs[] = {
      EGL_CONTEXT_CLIENT_VERSION, 3,
      EGL_NONE,
  };
  egl_context_ = eglCreateContext(egl_display_, egl_config_, EGL_NO_CONTEXT, context_attribs);
  return egl_context_ != EGL_NO_CONTEXT;
}

bool GlRenderer::setWindow(ANativeWindow *window, int32_t width, int32_t height) {
  destroySurface();
  if (window == nullptr) {
    return true;
  }
  if (!initEglContext()) {
    return false;
  }

  EGLint format = 0;
  eglGetConfigAttrib(egl_display_, egl_config_, EGL_NATIVE_VISUAL_ID, &format);
  ANativeWindow_setBuffersGeometry(window, 0, 0, format);

  egl_surface_ = eglCreateWindowSurface(egl_display_, egl_config_, window, nullptr);
  if (egl_surface_ == EGL_NO_SURFACE) {
    return false;
  }
  ANativeWindow_acquire(window);
  window_ = window;

  if (!eglMakeCurrent(egl_display_, egl_surface_, egl_surface_, egl_context_)) {
    destroySurface();
    return false;
  }
  eglSwapInterval(egl_display_, 1);

  surface_width_ = width > 0 ? width : ANativeWindow_getWidth(window);
  surface_height_ = height > 0 ? height : ANativeWindow_getHeight(window);

  if (!gl_initialized_ && !initGlResources()) {
    destroySurface();
    return false;
  }
  return true;
}

void GlRenderer::resizeSurface(int32_t width, int32_t height) {
  if (width > 0) surface_width_ = width;
  if (height > 0) surface_height_ = height;
}

void GlRenderer::destroySurface() {
  if (egl_display_ != EGL_NO_DISPLAY) {
    eglMakeCurrent(egl_display_, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    if (egl_surface_ != EGL_NO_SURFACE) {
      eglDestroySurface(egl_display_, egl_surface_);
      egl_surface_ = EGL_NO_SURFACE;
    }
  }
  if (window_ != nullptr) {
    ANativeWindow_release(window_);
    window_ = nullptr;
  }
  surface_width_ = 0;
  surface_height_ = 0;
}

void GlRenderer::destroyGlResources() {
  if (!gl_initialized_) {
    return;
  }
  if (quad_program_ != 0) glDeleteProgram(quad_program_);
  if (mono_program_ != 0) glDeleteProgram(mono_program_);
  if (color_program_ != 0) glDeleteProgram(color_program_);
  if (quad_vbo_ != 0) glDeleteBuffers(1, &quad_vbo_);
  if (quad_vao_ != 0) glDeleteVertexArrays(1, &quad_vao_);
  if (glyph_vbo_ != 0) glDeleteBuffers(1, &glyph_vbo_);
  if (glyph_vao_ != 0) glDeleteVertexArrays(1, &glyph_vao_);
  if (mono_atlas_tex_ != 0) glDeleteTextures(1, &mono_atlas_tex_);
  if (color_atlas_tex_ != 0) glDeleteTextures(1, &color_atlas_tex_);

  quad_program_ = 0;
  mono_program_ = 0;
  color_program_ = 0;
  quad_vbo_ = 0;
  quad_vao_ = 0;
  glyph_vbo_ = 0;
  glyph_vao_ = 0;
  mono_atlas_tex_ = 0;
  color_atlas_tex_ = 0;
  gl_initialized_ = false;
}

void GlRenderer::destroyAll() {
  if (row_cells_ != nullptr) {
    ghostty_render_state_row_cells_free(row_cells_);
    row_cells_ = nullptr;
  }
  if (row_iter_ != nullptr) {
    ghostty_render_state_row_iterator_free(row_iter_);
    row_iter_ = nullptr;
  }
  if (egl_display_ != EGL_NO_DISPLAY && egl_context_ != EGL_NO_CONTEXT &&
      egl_surface_ != EGL_NO_SURFACE &&
      eglMakeCurrent(egl_display_, egl_surface_, egl_surface_, egl_context_)) {
    destroyGlResources();
  } else {
    // Surface may already be destroyed; clear tracked handles without invoking GL without a context.
    quad_program_ = 0;
    mono_program_ = 0;
    color_program_ = 0;
    quad_vbo_ = 0;
    quad_vao_ = 0;
    glyph_vbo_ = 0;
    glyph_vao_ = 0;
    mono_atlas_tex_ = 0;
    color_atlas_tex_ = 0;
    gl_initialized_ = false;
  }
  destroySurface();
  if (egl_display_ != EGL_NO_DISPLAY) {
    if (egl_context_ != EGL_NO_CONTEXT) {
      eglDestroyContext(egl_display_, egl_context_);
      egl_context_ = EGL_NO_CONTEXT;
    }
    // Never call eglTerminate() on process-shared EGL_DEFAULT_DISPLAY.
    egl_display_ = EGL_NO_DISPLAY;
  }
  glyph_cache_.clear();
  mono_packer_.resetForEviction();
  color_packer_.resetForEviction();
}

void GlRenderer::clearAtlasTexture(GLuint tex, bool is_color) {
  glBindTexture(GL_TEXTURE_2D, tex);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);

  glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
  if (is_color) {
    glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
    std::vector<uint8_t> zeros(static_cast<size_t>(kAtlasSize) * kAtlasSize * 4, 0);
    glTexImage2D(
        GL_TEXTURE_2D, 0, GL_RGBA8, kAtlasSize, kAtlasSize, 0, GL_RGBA, GL_UNSIGNED_BYTE,
        zeros.data());
  } else {
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    std::vector<uint8_t> zeros(static_cast<size_t>(kAtlasSize) * kAtlasSize, 0);
    glTexImage2D(
        GL_TEXTURE_2D, 0, GL_R8, kAtlasSize, kAtlasSize, 0, GL_RED, GL_UNSIGNED_BYTE,
        zeros.data());
  }
  glBindTexture(GL_TEXTURE_2D, 0);
}

bool GlRenderer::initGlResources() {
  quad_program_ = linkProgram(kQuadVertexShader, kQuadFragmentShader);
  mono_program_ = linkProgram(kGlyphVertexShader, kMonoGlyphFragmentShader);
  color_program_ = linkProgram(kGlyphVertexShader, kColorGlyphFragmentShader);
  if (quad_program_ == 0 || mono_program_ == 0 || color_program_ == 0) {
    destroyGlResources();
    return false;
  }

  quad_viewport_loc_ = glGetUniformLocation(quad_program_, "uViewport");
  mono_viewport_loc_ = glGetUniformLocation(mono_program_, "uViewport");
  mono_atlas_loc_ = glGetUniformLocation(mono_program_, "uAtlas");
  color_viewport_loc_ = glGetUniformLocation(color_program_, "uViewport");
  color_atlas_loc_ = glGetUniformLocation(color_program_, "uAtlas");

  glGenVertexArrays(1, &quad_vao_);
  glGenBuffers(1, &quad_vbo_);
  glBindVertexArray(quad_vao_);
  glBindBuffer(GL_ARRAY_BUFFER, quad_vbo_);
  glEnableVertexAttribArray(0);
  glVertexAttribPointer(0, 4, GL_FLOAT, GL_FALSE, sizeof(QuadInstance), reinterpret_cast<void *>(0));
  glVertexAttribDivisor(0, 1);
  glEnableVertexAttribArray(1);
  glVertexAttribPointer(
      1, 4, GL_FLOAT, GL_FALSE, sizeof(QuadInstance), reinterpret_cast<void *>(4 * sizeof(float)));
  glVertexAttribDivisor(1, 1);

  glGenVertexArrays(1, &glyph_vao_);
  glGenBuffers(1, &glyph_vbo_);
  glBindVertexArray(glyph_vao_);
  glBindBuffer(GL_ARRAY_BUFFER, glyph_vbo_);
  glEnableVertexAttribArray(0);
  glVertexAttribPointer(0, 4, GL_FLOAT, GL_FALSE, sizeof(GlyphInstance), reinterpret_cast<void *>(0));
  glVertexAttribDivisor(0, 1);
  glEnableVertexAttribArray(1);
  glVertexAttribPointer(
      1, 4, GL_FLOAT, GL_FALSE, sizeof(GlyphInstance), reinterpret_cast<void *>(4 * sizeof(float)));
  glVertexAttribDivisor(1, 1);
  glEnableVertexAttribArray(2);
  glVertexAttribPointer(
      2, 4, GL_FLOAT, GL_FALSE, sizeof(GlyphInstance), reinterpret_cast<void *>(8 * sizeof(float)));
  glVertexAttribDivisor(2, 1);

  glBindVertexArray(0);
  glBindBuffer(GL_ARRAY_BUFFER, 0);

  glGenTextures(1, &mono_atlas_tex_);
  glGenTextures(1, &color_atlas_tex_);
  clearAtlasTexture(mono_atlas_tex_, false);
  clearAtlasTexture(color_atlas_tex_, true);

  if (row_iter_ == nullptr) {
    (void)ghostty_render_state_row_iterator_new(nullptr, &row_iter_);
  }
  if (row_cells_ == nullptr) {
    (void)ghostty_render_state_row_cells_new(nullptr, &row_cells_);
  }

  gl_initialized_ = true;
  return true;
}

void GlRenderer::invalidateAtlases() {
  glyph_cache_.clear();
  mono_packer_.resetForEviction();
  color_packer_.resetForEviction();
  if (gl_initialized_ && hasSurface()) {
    if (eglMakeCurrent(egl_display_, egl_surface_, egl_surface_, egl_context_)) {
      clearAtlasTexture(mono_atlas_tex_, false);
      clearAtlasTexture(color_atlas_tex_, true);
    }
  }
}

bool GlRenderer::rasterizeAndUploadGlyph(
    JNIEnv *env,
    jobject rasterizer_ref,
    jmethodID rasterize_mid,
    jintArray out_metrics_array,
    const GlyphKey &key,
    GlyphEntry &out_entry,
    bool &out_evicted_atlas) {
  out_evicted_atlas = false;
  if (env == nullptr || rasterizer_ref == nullptr || rasterize_mid == nullptr ||
      out_metrics_array == nullptr) {
    return false;
  }

  const jsize utf8_len = static_cast<jsize>(key.utf8.size());
  jbyteArray utf8_arr = env->NewByteArray(utf8_len);
  if (utf8_arr == nullptr || env->ExceptionCheck()) {
    if (env->ExceptionCheck()) env->ExceptionClear();
    return false;
  }
  if (utf8_len > 0) {
    env->SetByteArrayRegion(
        utf8_arr, 0, utf8_len, reinterpret_cast<const jbyte *>(key.utf8.data()));
    if (env->ExceptionCheck()) {
      env->ExceptionClear();
      env->DeleteLocalRef(utf8_arr);
      return false;
    }
  }

  const jboolean bold = (key.style_bits & 1u) != 0 ? JNI_TRUE : JNI_FALSE;
  const jboolean italic = (key.style_bits & 2u) != 0 ? JNI_TRUE : JNI_FALSE;

  jobject bitmap = env->CallObjectMethod(
      rasterizer_ref,
      rasterize_mid,
      utf8_arr,
      bold,
      italic,
      static_cast<jint>(key.span_cols),
      out_metrics_array);
  env->DeleteLocalRef(utf8_arr);

  if (env->ExceptionCheck()) {
    env->ExceptionClear();
    if (bitmap != nullptr) env->DeleteLocalRef(bitmap);
    return false;
  }

  jint metrics[5] = {0, 0, 0, 0, 0};
  env->GetIntArrayRegion(out_metrics_array, 0, 5, metrics);
  if (env->ExceptionCheck()) {
    env->ExceptionClear();
    if (bitmap != nullptr) env->DeleteLocalRef(bitmap);
    return false;
  }

  const int32_t glyph_w = metrics[0];
  const int32_t glyph_h = metrics[1];
  const bool is_color = metrics[2] != 0;
  const int32_t offset_x = metrics[3];
  const int32_t offset_y = metrics[4];

  if (bitmap == nullptr || glyph_w <= 0 || glyph_h <= 0) {
    if (bitmap != nullptr) env->DeleteLocalRef(bitmap);
    out_entry = {};
    out_entry.empty = true;
    return true;
  }

  AndroidBitmapInfo info{};
  if (AndroidBitmap_getInfo(env, bitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS) {
    env->DeleteLocalRef(bitmap);
    return false;
  }

  const int32_t clamped_w = std::min(glyph_w, static_cast<int32_t>(info.width));
  const int32_t clamped_h = std::min(glyph_h, static_cast<int32_t>(info.height));
  if (clamped_w <= 0 || clamped_h <= 0) {
    env->DeleteLocalRef(bitmap);
    out_entry = {};
    out_entry.empty = true;
    return true;
  }

  const bool actual_color = (info.format == ANDROID_BITMAP_FORMAT_RGBA_8888) && is_color;
  ShelfPacker &packer = actual_color ? color_packer_ : mono_packer_;
  GLuint tex = actual_color ? color_atlas_tex_ : mono_atlas_tex_;

  AtlasRect rect = packer.allocate(clamped_w, clamped_h);
  if (!rect.valid) {
    // Atlas full: evict all entries for this atlas and reset shelf packer.
    for (auto it = glyph_cache_.begin(); it != glyph_cache_.end();) {
      if (!it->second.empty && it->second.is_color == actual_color) {
        it = glyph_cache_.erase(it);
      } else {
        ++it;
      }
    }
    packer.resetForEviction();
    clearAtlasTexture(tex, actual_color);
    out_evicted_atlas = true;
    rect = packer.allocate(clamped_w, clamped_h);
    if (!rect.valid) {
      env->DeleteLocalRef(bitmap);
      return false;
    }
  }

  void *pixels = nullptr;
  if (AndroidBitmap_lockPixels(env, bitmap, &pixels) != ANDROID_BITMAP_RESULT_SUCCESS ||
      pixels == nullptr) {
    env->DeleteLocalRef(bitmap);
    return false;
  }

  glBindTexture(GL_TEXTURE_2D, tex);
  if (actual_color) {
    glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
    glPixelStorei(GL_UNPACK_ROW_LENGTH, static_cast<GLint>(info.stride / 4));
    glTexSubImage2D(
        GL_TEXTURE_2D, 0, rect.x, rect.y, clamped_w, clamped_h, GL_RGBA, GL_UNSIGNED_BYTE, pixels);
  } else {
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    glPixelStorei(GL_UNPACK_ROW_LENGTH, static_cast<GLint>(info.stride));
    glTexSubImage2D(
        GL_TEXTURE_2D, 0, rect.x, rect.y, clamped_w, clamped_h, GL_RED, GL_UNSIGNED_BYTE, pixels);
  }
  glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
  glBindTexture(GL_TEXTURE_2D, 0);

  AndroidBitmap_unlockPixels(env, bitmap);
  env->DeleteLocalRef(bitmap);

  const float inv = 1.0f / static_cast<float>(kAtlasSize);
  out_entry.u0 = static_cast<float>(rect.x) * inv;
  out_entry.v0 = static_cast<float>(rect.y) * inv;
  out_entry.u1 = static_cast<float>(rect.x + rect.width) * inv;
  out_entry.v1 = static_cast<float>(rect.y + rect.height) * inv;
  out_entry.width = clamped_w;
  out_entry.height = clamped_h;
  out_entry.offset_x = offset_x;
  out_entry.offset_y = offset_y;
  out_entry.is_color = actual_color;
  out_entry.empty = false;
  return true;
}

void GlRenderer::flushQuads(const std::vector<QuadInstance> &quads) {
  if (quads.empty()) {
    return;
  }
  glUseProgram(quad_program_);
  glUniform2f(
      quad_viewport_loc_, static_cast<float>(surface_width_), static_cast<float>(surface_height_));
  glBindVertexArray(quad_vao_);
  glBindBuffer(GL_ARRAY_BUFFER, quad_vbo_);
  glBufferData(
      GL_ARRAY_BUFFER,
      static_cast<GLsizeiptr>(quads.size() * sizeof(QuadInstance)),
      quads.data(),
      GL_STREAM_DRAW);
  glDrawArraysInstanced(GL_TRIANGLE_STRIP, 0, 4, static_cast<GLsizei>(quads.size()));
  glBindVertexArray(0);
}

void GlRenderer::flushGlyphs(const std::vector<GlyphInstance> &glyphs, bool is_color) {
  if (glyphs.empty()) {
    return;
  }
  glUseProgram(is_color ? color_program_ : mono_program_);
  glUniform2f(
      is_color ? color_viewport_loc_ : mono_viewport_loc_,
      static_cast<float>(surface_width_),
      static_cast<float>(surface_height_));
  glActiveTexture(GL_TEXTURE0);
  glBindTexture(GL_TEXTURE_2D, is_color ? color_atlas_tex_ : mono_atlas_tex_);
  glUniform1i(is_color ? color_atlas_loc_ : mono_atlas_loc_, 0);

  if (is_color) {
    glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
  } else {
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
  }

  glBindVertexArray(glyph_vao_);
  glBindBuffer(GL_ARRAY_BUFFER, glyph_vbo_);
  glBufferData(
      GL_ARRAY_BUFFER,
      static_cast<GLsizeiptr>(glyphs.size() * sizeof(GlyphInstance)),
      glyphs.data(),
      GL_STREAM_DRAW);
  glDrawArraysInstanced(GL_TRIANGLE_STRIP, 0, 4, static_cast<GLsizei>(glyphs.size()));
  glBindVertexArray(0);
  glBindTexture(GL_TEXTURE_2D, 0);

  if (is_color) {
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
  }
}

void GlRenderer::checkGlErrors(RenderTelemetry &telemetry) {
  GLenum err = GL_NO_ERROR;
  while ((err = glGetError()) != GL_NO_ERROR) {
    telemetry.gl_error_count.fetch_add(1, std::memory_order_relaxed);
    __android_log_print(ANDROID_LOG_ERROR, kLogTag, "GL error: 0x%x", err);
  }
}

bool GlRenderer::renderFrame(
    JNIEnv *env,
    jobject rasterizer_ref,
    jmethodID rasterize_mid,
    jintArray out_metrics_array,
    ShinGhosttySession *session,
    const TerminalPaletteNative &palette,
    const TerminalSelectionNative &selection,
    const ComposingRangeNative &composing,
    bool draw_cursor,
    RenderTelemetry &telemetry,
    bool *out_cursor_visible_from_terminal) {
  if (!hasSurface() || !gl_initialized_ || surface_width_ <= 0 || surface_height_ <= 0) {
    return false;
  }
  if (!eglMakeCurrent(egl_display_, egl_surface_, egl_surface_, egl_context_)) {
    return false;
  }

  const RgbaColor default_bg = argbToRgba(palette.bg_argb);
  const RgbaColor default_fg = argbToRgba(palette.fg_argb);
  const RgbaColor cursor_col = argbToRgba(palette.cursor_argb);
  const RgbaColor selection_col = argbToRgba(palette.selection_argb);

  glViewport(0, 0, surface_width_, surface_height_);
  glEnable(GL_BLEND);
  glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
  glClearColor(default_bg.r, default_bg.g, default_bg.b, 1.0f);
  glClear(GL_COLOR_BUFFER_BIT);

  if (session != nullptr && shin_ghostty_session_is_valid(session) &&
      row_iter_ != nullptr && row_cells_ != nullptr) {
    const float cell_w = static_cast<float>(std::max(1, palette.cell_width_px));
    const float cell_h = static_cast<float>(std::max(1, palette.cell_height_px));

    pthread_mutex_lock(&session->render_mutex);
    pthread_mutex_lock(&session->mutex);
    const GhosttyResult begin_res =
        ghostty_render_state_begin_update(session->render_state, session->terminal);
    pthread_mutex_unlock(&session->mutex);

    if (begin_res == GHOSTTY_SUCCESS) {
      (void)ghostty_render_state_end_update(session->render_state);

      GhosttyRenderStateColors render_colors = GHOSTTY_INIT_SIZED(GhosttyRenderStateColors);
      (void)ghostty_render_state_get(
          session->render_state, GHOSTTY_RENDER_STATE_DATA_COLORS, &render_colors);

      GhosttyRenderStateCursor cursor = GHOSTTY_INIT_SIZED(GhosttyRenderStateCursor);
      (void)ghostty_render_state_get(
          session->render_state, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor);
      if (out_cursor_visible_from_terminal != nullptr) {
        *out_cursor_visible_from_terminal = cursor.visible && cursor.viewport_has_value;
      }

      // Allow at most 1 retry if a glyph atlas fills and resets mid-frame.
      for (int attempt = 0; attempt < 2; ++attempt) {
        bg_quads_.clear();
        decor_quads_.clear();
        mono_glyphs_.clear();
        color_glyphs_.clear();
        bool restarted_for_eviction = false;

        if (ghostty_render_state_get(
                session->render_state, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &row_iter_) ==
            GHOSTTY_SUCCESS) {
          int32_t row_idx = 0;
          while (ghostty_render_state_row_iterator_next(row_iter_)) {
            const float row_y = static_cast<float>(row_idx) * cell_h;
            if (row_y >= static_cast<float>(surface_height_)) {
              break;
            }
            if (ghostty_render_state_row_get(
                    row_iter_, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &row_cells_) !=
                GHOSTTY_SUCCESS) {
              ++row_idx;
              continue;
            }

            int32_t col_idx = 0;
            while (ghostty_render_state_row_cells_next(row_cells_)) {
              const float cell_x = static_cast<float>(col_idx) * cell_w;
              if (cell_x >= static_cast<float>(surface_width_)) {
                break;
              }

              GhosttyCell raw_cell = 0;
              (void)ghostty_render_state_row_cells_get(
                  row_cells_, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &raw_cell);

              GhosttyCellWide wide = GHOSTTY_CELL_WIDE_NARROW;
              (void)ghostty_cell_get(raw_cell, GHOSTTY_CELL_DATA_WIDE, &wide);

              GhosttyCellContentTag content_tag = GHOSTTY_CELL_CONTENT_CODEPOINT;
              (void)ghostty_cell_get(raw_cell, GHOSTTY_CELL_DATA_CONTENT_TAG, &content_tag);

              bool has_styling = false;
              (void)ghostty_render_state_row_cells_get(
                  row_cells_, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_HAS_STYLING, &has_styling);

              GhosttyStyle style{};
              if (has_styling) {
                (void)ghostty_render_state_row_cells_get(
                    row_cells_, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &style);
              }

              RgbaColor bg = default_bg;
              bool has_explicit_bg = false;
              if (content_tag == GHOSTTY_CELL_CONTENT_BG_COLOR_RGB) {
                GhosttyColorRgb c{};
                if (ghostty_cell_get(raw_cell, GHOSTTY_CELL_DATA_COLOR_RGB, &c) ==
                    GHOSTTY_SUCCESS) {
                  bg = rgbToRgba(c);
                  has_explicit_bg = true;
                }
              } else if (content_tag == GHOSTTY_CELL_CONTENT_BG_COLOR_PALETTE) {
                GhosttyColorPaletteIndex idx = 0;
                if (ghostty_cell_get(raw_cell, GHOSTTY_CELL_DATA_COLOR_PALETTE, &idx) ==
                    GHOSTTY_SUCCESS) {
                  bg = resolvePaletteIndex(idx, palette, render_colors);
                  has_explicit_bg = true;
                }
              } else if (style.bg_color.tag == GHOSTTY_STYLE_COLOR_RGB) {
                bg = rgbToRgba(style.bg_color.value.rgb);
                has_explicit_bg = true;
              } else if (style.bg_color.tag == GHOSTTY_STYLE_COLOR_PALETTE) {
                bg = resolvePaletteIndex(style.bg_color.value.palette, palette, render_colors);
                has_explicit_bg = true;
              }

              RgbaColor fg = default_fg;
              if (style.fg_color.tag == GHOSTTY_STYLE_COLOR_RGB) {
                fg = rgbToRgba(style.fg_color.value.rgb);
              } else if (style.fg_color.tag == GHOSTTY_STYLE_COLOR_PALETTE) {
                fg = resolvePaletteIndex(style.fg_color.value.palette, palette, render_colors);
              }

              if ((style.flags & GHOSTTY_STYLE_FLAG_INVERSE) != 0) {
                std::swap(fg, bg);
                has_explicit_bg = true;
              }
              if ((style.flags & GHOSTTY_STYLE_FLAG_FAINT) != 0) {
                fg.a *= 0.6f;
              }

              if (has_explicit_bg) {
                bg_quads_.push_back({cell_x, row_y, cell_w, cell_h, bg.r, bg.g, bg.b, 1.0f});
              }

              if (isCellSelected(row_idx, col_idx, selection)) {
                bg_quads_.push_back(
                    {cell_x, row_y, cell_w, cell_h, selection_col.r, selection_col.g,
                     selection_col.b, selection_col.a});
              }

              // Decorations: underline, strikethrough, overline.
              const int underline_style = GHOSTTY_STYLE_UNDERLINE(style);
              if (underline_style != GHOSTTY_SGR_UNDERLINE_NONE) {
                RgbaColor ul_col = fg;
                if (style.underline_color.tag == GHOSTTY_STYLE_COLOR_RGB) {
                  ul_col = rgbToRgba(style.underline_color.value.rgb);
                } else if (style.underline_color.tag == GHOSTTY_STYLE_COLOR_PALETTE) {
                  ul_col = resolvePaletteIndex(
                      style.underline_color.value.palette, palette, render_colors);
                }
                const float thickness = std::max(1.5f, cell_h * 0.06f);
                decor_quads_.push_back(
                    {cell_x, row_y + cell_h - thickness - 1.0f, cell_w, thickness,
                     ul_col.r, ul_col.g, ul_col.b, ul_col.a});
              }
              if ((style.flags & GHOSTTY_STYLE_FLAG_STRIKETHROUGH) != 0) {
                const float thickness = std::max(1.5f, cell_h * 0.06f);
                decor_quads_.push_back(
                    {cell_x, row_y + cell_h * 0.5f, cell_w, thickness, fg.r, fg.g, fg.b, fg.a});
              }
              if ((style.flags & GHOSTTY_STYLE_FLAG_OVERLINE) != 0) {
                const float thickness = std::max(1.5f, cell_h * 0.06f);
                decor_quads_.push_back(
                    {cell_x, row_y + 1.0f, cell_w, thickness, fg.r, fg.g, fg.b, fg.a});
              }

              // Text glyph extraction (skip spacer tails/heads and invisible text).
              if (wide != GHOSTTY_CELL_WIDE_SPACER_TAIL &&
                  wide != GHOSTTY_CELL_WIDE_SPACER_HEAD &&
                  (style.flags & GHOSTTY_STYLE_FLAG_INVISIBLE) == 0 &&
                  (content_tag == GHOSTTY_CELL_CONTENT_CODEPOINT ||
                   content_tag == GHOSTTY_CELL_CONTENT_CODEPOINT_GRAPHEME)) {
                uint8_t utf8_stack[64];
                GhosttyBuffer buf{utf8_stack, sizeof(utf8_stack), 0};
                GhosttyResult u_res = ghostty_render_state_row_cells_get(
                    row_cells_, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &buf);
                std::string utf8_str;
                if (u_res == GHOSTTY_SUCCESS && buf.len > 0) {
                  if (!(buf.len == 1 && utf8_stack[0] == ' ')) {
                    utf8_str.assign(reinterpret_cast<const char *>(utf8_stack), buf.len);
                  }
                } else if (u_res == GHOSTTY_OUT_OF_SPACE && buf.len > 0) {
                  utf8_str.resize(buf.len);
                  GhosttyBuffer heap_buf{
                      reinterpret_cast<uint8_t *>(utf8_str.data()), utf8_str.size(), 0};
                  if (ghostty_render_state_row_cells_get(
                          row_cells_,
                          GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8,
                          &heap_buf) != GHOSTTY_SUCCESS) {
                    utf8_str.clear();
                  }
                }

                if (!utf8_str.empty()) {
                  GlyphKey key;
                  key.utf8 = std::move(utf8_str);
                  key.style_bits =
                      static_cast<uint8_t>(((style.flags & GHOSTTY_STYLE_FLAG_BOLD) ? 1u : 0u) |
                                           ((style.flags & GHOSTTY_STYLE_FLAG_ITALIC) ? 2u : 0u));
                  key.span_cols = (wide == GHOSTTY_CELL_WIDE_WIDE) ? 2 : 1;

                  auto it = glyph_cache_.find(key);
                  GlyphEntry entry{};
                  if (it != glyph_cache_.end()) {
                    telemetry.atlas_hits.fetch_add(1, std::memory_order_relaxed);
                    entry = it->second;
                  } else {
                    telemetry.atlas_misses.fetch_add(1, std::memory_order_relaxed);
                    bool evicted = false;
                    if (rasterizeAndUploadGlyph(
                            env,
                            rasterizer_ref,
                            rasterize_mid,
                            out_metrics_array,
                            key,
                            entry,
                            evicted)) {
                      glyph_cache_.emplace(std::move(key), entry);
                      if (evicted && attempt == 0) {
                        restarted_for_eviction = true;
                        break;
                      }
                    } else {
                      entry.empty = true;
                    }
                  }

                  if (!entry.empty && entry.width > 0 && entry.height > 0) {
                    GlyphInstance gi{
                        cell_x + static_cast<float>(entry.offset_x),
                        row_y + static_cast<float>(entry.offset_y),
                        static_cast<float>(entry.width),
                        static_cast<float>(entry.height),
                        entry.u0,
                        entry.v0,
                        entry.u1,
                        entry.v1,
                        fg.r,
                        fg.g,
                        fg.b,
                        fg.a,
                    };
                    if (entry.is_color) {
                      color_glyphs_.push_back(gi);
                    } else {
                      mono_glyphs_.push_back(gi);
                    }
                  }
                }
              }

              ++col_idx;
            }
            if (restarted_for_eviction) {
              break;
            }
            ++row_idx;
          }
        }

        if (!restarted_for_eviction) {
          break;
        }
      }

      // IME composing underline range.
      if (composing.length > 0 && composing.row >= 0 && composing.start_col >= 0) {
        const float cx = static_cast<float>(composing.start_col) * cell_w;
        const float cy = static_cast<float>(composing.row) * cell_h + cell_h - 3.0f;
        const float cw = static_cast<float>(composing.length) * cell_w;
        decor_quads_.push_back({cx, cy, cw, 2.5f, default_fg.r, default_fg.g, default_fg.b, 0.9f});
      }

      // Cursor rendering inside GLES 3.0.
      if (draw_cursor && cursor.visible && cursor.viewport_has_value) {
        const float cx = static_cast<float>(cursor.viewport_x) * cell_w;
        const float cy = static_cast<float>(cursor.viewport_y) * cell_h;
        const int32_t style_to_draw = palette.cursor_style;
        if (style_to_draw == 0) {
          // BAR
          decor_quads_.push_back(
              {cx, cy, std::max(2.0f, cell_w * 0.14f), cell_h,
               cursor_col.r, cursor_col.g, cursor_col.b, 0.95f});
        } else if (style_to_draw == 2) {
          // UNDERLINE
          const float h = std::max(2.5f, cell_h * 0.10f);
          decor_quads_.push_back(
              {cx, cy + cell_h - h, cell_w, h, cursor_col.r, cursor_col.g, cursor_col.b, 0.95f});
        } else {
          // BLOCK
          decor_quads_.push_back(
              {cx, cy, cell_w, cell_h, cursor_col.r, cursor_col.g, cursor_col.b, 0.72f});
        }
      }

      (void)ghostty_render_state_clean(session->render_state);
    }
    pthread_mutex_unlock(&session->render_mutex);

    // Pass 1: Background & selection quads.
    flushQuads(bg_quads_);
    // Pass 2: Dual-Atlas monochrome (GL_R8) and color emoji (GL_RGBA8) glyph quads.
    flushGlyphs(mono_glyphs_, false);
    flushGlyphs(color_glyphs_, true);
    // Pass 3: Decorations (underline/strikethrough/overline/composing) & cursor.
    flushQuads(decor_quads_);
  }

  checkGlErrors(telemetry);
  eglSwapBuffers(egl_display_, egl_surface_);
  telemetry.frames_rendered.fetch_add(1, std::memory_order_release);
  return true;
}

}  // namespace shin::terminalgl
