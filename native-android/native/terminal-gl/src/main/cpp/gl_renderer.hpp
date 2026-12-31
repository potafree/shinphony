#pragma once

#include "atlas_packer.hpp"
#include "shin_ghostty_session.h"

#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <android/native_window.h>
#include <jni.h>

#include <array>
#include <atomic>
#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

namespace shin::terminalgl {

struct RgbaColor {
  float r = 0.0f;
  float g = 0.0f;
  float b = 0.0f;
  float a = 1.0f;
};

struct TerminalPaletteNative {
  uint32_t fg_argb = 0xFFE6E8ECu;
  uint32_t bg_argb = 0xFF1A1B1Eu;
  uint32_t cursor_argb = 0xFFE6E8ECu;
  uint32_t selection_argb = 0x554A90E2u;
  std::array<uint32_t, 16> ansi16_argb = {
      0xFF1E1F22u, 0xFFE06C75u, 0xFF98C379u, 0xFFE5C07Bu,
      0xFF61AFEFu, 0xFFC678DDu, 0xFF56B6C2u, 0xFFABB2BFu,
      0xFF5C6370u, 0xFFE88388u, 0xFFA8CC8Cu, 0xFFDBAB79u,
      0xFF71BEF2u, 0xFFD290E4u, 0xFF66C2CDu, 0xFFFFFFFFu,
  };
  int32_t cursor_style = 1;  // 0=BAR, 1=BLOCK, 2=UNDERLINE
  bool cursor_blink_enabled = true;
  bool power_save_mode = false;
  int32_t cell_width_px = 18;
  int32_t cell_height_px = 36;
  int32_t baseline_offset_px = 28;
};

struct TerminalSelectionNative {
  bool active = false;
  int32_t start_row = 0;
  int32_t start_col = 0;
  int32_t end_row = 0;
  int32_t end_col = 0;
  bool rectangular = false;
};

struct ComposingRangeNative {
  int32_t row = 0;
  int32_t start_col = 0;
  int32_t length = 0;
};

struct RenderTelemetry {
  std::atomic<int64_t> frames_rendered{0};
  std::atomic<int64_t> gl_error_count{0};
  std::atomic<int64_t> atlas_hits{0};
  std::atomic<int64_t> atlas_misses{0};
  std::atomic<int64_t> idle_callbacks_skipped{0};
};

class GlRenderer {
 public:
  static constexpr int32_t kAtlasSize = 1024;

  GlRenderer() : mono_packer_(kAtlasSize, kAtlasSize, 1), color_packer_(kAtlasSize, kAtlasSize, 1) {}
  ~GlRenderer();

  GlRenderer(const GlRenderer &) = delete;
  GlRenderer &operator=(const GlRenderer &) = delete;

  bool setWindow(ANativeWindow *window, int32_t width, int32_t height);
  void resizeSurface(int32_t width, int32_t height);
  void destroySurface();
  void destroyAll();
  bool hasSurface() const { return egl_surface_ != EGL_NO_SURFACE && egl_context_ != EGL_NO_CONTEXT; }

  void invalidateAtlases();

  bool renderFrame(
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
      bool *out_cursor_visible_from_terminal);

 private:
  struct QuadInstance {
    float x, y, w, h;
    float r, g, b, a;
  };

  struct GlyphInstance {
    float x, y, w, h;
    float u0, v0, u1, v1;
    float r, g, b, a;
  };

  struct GlyphKey {
    std::string utf8;
    uint8_t style_bits = 0;
    uint8_t span_cols = 1;

    bool operator==(const GlyphKey &other) const {
      return style_bits == other.style_bits && span_cols == other.span_cols && utf8 == other.utf8;
    }
  };

  struct GlyphKeyHash {
    size_t operator()(const GlyphKey &k) const noexcept {
      size_t h = std::hash<std::string>{}(k.utf8);
      h ^= static_cast<size_t>(k.style_bits) * 0x9e3779b9u + (h << 6) + (h >> 2);
      h ^= static_cast<size_t>(k.span_cols) * 0x517cc1b7u + (h << 6) + (h >> 2);
      return h;
    }
  };

  struct GlyphEntry {
    float u0 = 0.0f;
    float v0 = 0.0f;
    float u1 = 0.0f;
    float v1 = 0.0f;
    int32_t width = 0;
    int32_t height = 0;
    int32_t offset_x = 0;
    int32_t offset_y = 0;
    bool is_color = false;
    bool empty = false;
  };

  bool initEglContext();
  bool initGlResources();
  void destroyGlResources();
  void clearAtlasTexture(GLuint tex, bool is_color);
  bool rasterizeAndUploadGlyph(
      JNIEnv *env,
      jobject rasterizer_ref,
      jmethodID rasterize_mid,
      jintArray out_metrics_array,
      const GlyphKey &key,
      GlyphEntry &out_entry,
      bool &out_evicted_atlas);

  void flushQuads(const std::vector<QuadInstance> &quads);
  void flushGlyphs(const std::vector<GlyphInstance> &glyphs, bool is_color);
  void checkGlErrors(RenderTelemetry &telemetry);

  static RgbaColor argbToRgba(uint32_t argb);
  static RgbaColor rgbToRgba(GhosttyColorRgb rgb, float a = 1.0f);
  static bool isCellSelected(
      int32_t row, int32_t col, const TerminalSelectionNative &sel);

  EGLDisplay egl_display_ = EGL_NO_DISPLAY;
  EGLConfig egl_config_ = nullptr;
  EGLContext egl_context_ = EGL_NO_CONTEXT;
  EGLSurface egl_surface_ = EGL_NO_SURFACE;
  ANativeWindow *window_ = nullptr;
  int32_t surface_width_ = 0;
  int32_t surface_height_ = 0;

  bool gl_initialized_ = false;
  GLuint quad_program_ = 0;
  GLuint mono_program_ = 0;
  GLuint color_program_ = 0;
  GLint quad_viewport_loc_ = -1;
  GLint mono_viewport_loc_ = -1;
  GLint mono_atlas_loc_ = -1;
  GLint color_viewport_loc_ = -1;
  GLint color_atlas_loc_ = -1;

  GLuint quad_vao_ = 0;
  GLuint quad_vbo_ = 0;
  GLuint glyph_vao_ = 0;
  GLuint glyph_vbo_ = 0;

  GLuint mono_atlas_tex_ = 0;
  GLuint color_atlas_tex_ = 0;
  ShelfPacker mono_packer_;
  ShelfPacker color_packer_;
  std::unordered_map<GlyphKey, GlyphEntry, GlyphKeyHash> glyph_cache_;

  GhosttyRenderStateRowIterator row_iter_ = nullptr;
  GhosttyRenderStateRowCells row_cells_ = nullptr;

  std::vector<QuadInstance> bg_quads_;
  std::vector<QuadInstance> decor_quads_;
  std::vector<GlyphInstance> mono_glyphs_;
  std::vector<GlyphInstance> color_glyphs_;
};

}  // namespace shin::terminalgl
