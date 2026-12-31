#pragma once

#include <cstdint>
#include <vector>

namespace shin::terminalgl {

struct AtlasRect {
  int32_t x = 0;
  int32_t y = 0;
  int32_t width = 0;
  int32_t height = 0;
  bool valid = false;
};

class ShelfPacker {
 public:
  ShelfPacker(int32_t width, int32_t height, int32_t padding = 1)
      : width_(width), height_(height), padding_(padding) {}

  AtlasRect allocate(int32_t w, int32_t h) {
    if (w <= 0 || h <= 0 || w + padding_ * 2 > width_ || h + padding_ * 2 > height_) {
      return {};
    }

    const int32_t req_w = w + padding_;
    const int32_t req_h = h + padding_;

    // Best-fit existing shelf where height fits closely.
    int32_t best_idx = -1;
    int32_t best_waste = INT32_MAX;
    for (size_t i = 0; i < shelves_.size(); ++i) {
      const Shelf &s = shelves_[i];
      if (s.height >= req_h && s.next_x + req_w <= width_) {
        const int32_t waste = s.height - req_h;
        if (waste < best_waste) {
          best_waste = waste;
          best_idx = static_cast<int32_t>(i);
        }
      }
    }

    if (best_idx >= 0) {
      Shelf &s = shelves_[static_cast<size_t>(best_idx)];
      AtlasRect out{s.next_x, s.y, w, h, true};
      s.next_x += req_w;
      ++entry_count_;
      return out;
    }

    // Open a new shelf below existing shelves.
    if (next_y_ + req_h > height_) {
      return {};
    }
    const int32_t start_x = padding_;
    const int32_t start_y = next_y_ == 0 ? padding_ : next_y_;
    if (start_x + req_w > width_ || start_y + req_h > height_) {
      return {};
    }
    Shelf created{start_y, req_h, start_x + req_w};
    shelves_.push_back(created);
    next_y_ = start_y + req_h;
    ++entry_count_;
    return AtlasRect{start_x, start_y, w, h, true};
  }

  void resetForEviction() {
    shelves_.clear();
    next_y_ = 0;
    entry_count_ = 0;
    ++eviction_count_;
  }

  int32_t width() const { return width_; }
  int32_t height() const { return height_; }
  int32_t entryCount() const { return entry_count_; }
  int32_t evictionCount() const { return eviction_count_; }

 private:
  struct Shelf {
    int32_t y = 0;
    int32_t height = 0;
    int32_t next_x = 0;
  };

  int32_t width_;
  int32_t height_;
  int32_t padding_;
  int32_t next_y_ = 0;
  int32_t entry_count_ = 0;
  int32_t eviction_count_ = 0;
  std::vector<Shelf> shelves_;
};

}  // namespace shin::terminalgl
