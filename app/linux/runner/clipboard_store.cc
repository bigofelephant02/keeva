#include "clipboard_store.h"

#include <gdk-pixbuf/gdk-pixbuf.h>
#include <gtk/gtk.h>
#include <png.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <utility>

namespace keeva::linux_host {

namespace {

constexpr uint64_t kMaxRawImageBytes = 64ULL * 1024ULL * 1024ULL;
constexpr uint32_t kTargetText = 1;
constexpr uint32_t kTargetPasswordHint = 2;

std::optional<uint64_t> ParseToken(std::string_view token) {
  if (token.empty() || token.size() > 20) {
    return std::nullopt;
  }
  uint64_t acc = 0;
  for (unsigned char ch : token) {
    if (ch < '0' || ch > '9') {
      return std::nullopt;
    }
    const uint64_t digit = static_cast<uint64_t>(ch - '0');
    if (acc > (std::numeric_limits<uint64_t>::max() - digit) / 10) {
      return std::nullopt;
    }
    acc = acc * 10 + digit;
  }
  return acc > 0 ? std::optional<uint64_t>(acc) : std::nullopt;
}

std::pair<int, int> FitWithinEdge(int width, int height, int64_t max_edge_px) {
  if (width <= 0 || height <= 0 || max_edge_px <= 0) {
    return {0, 0};
  }
  const int max_dim = std::max(width, height);
  if (max_dim <= max_edge_px) {
    return {width, height};
  }
  const double scale = static_cast<double>(max_edge_px) / static_cast<double>(max_dim);
  const int dst_w = std::max(1, static_cast<int>(std::lround(width * scale)));
  const int dst_h = std::max(1, static_cast<int>(std::lround(height * scale)));
  return {dst_w, dst_h};
}

struct PngWriteState {
  std::vector<uint8_t>* out = nullptr;
  int64_t max_bytes = 0;
  bool overflow = false;
};

void PngWriteCallback(png_structp png_ptr, png_bytep data, png_size_t length) {
  auto* state = static_cast<PngWriteState*>(png_get_io_ptr(png_ptr));
  if (state == nullptr || state->out == nullptr || state->overflow) {
    return;
  }
  if (static_cast<int64_t>(state->out->size() + length) > state->max_bytes) {
    state->overflow = true;
    png_error(png_ptr, "tooLarge");
    return;
  }
  state->out->insert(state->out->end(), data, data + length);
}

void PngFlushCallback(png_structp) {}

void PngErrorCallback(png_structp png_ptr, png_const_charp) {
  longjmp(png_jmpbuf(png_ptr), 1);
}

void PngWarningCallback(png_structp, png_const_charp) {}

struct ClipboardPayload {
  ClipboardOwnershipTracker* tracker = nullptr;
  uint64_t generation = 0;
  bool alive = true;
};

void OnClipboardGet(
    GtkClipboard*,
    GtkSelectionData* selection_data,
    guint info,
    gpointer user_data) {
  auto* payload = static_cast<ClipboardPayload*>(user_data);
  if (payload == nullptr || !payload->alive || payload->tracker == nullptr) {
    return;
  }
  if (info == kTargetPasswordHint) {
    if (payload->tracker->IsOwnedConcealed(payload->generation)) {
      const char kSecret[] = "secret";
      gtk_selection_data_set(
          selection_data,
          gdk_atom_intern_static_string("x-kde-passwordManagerHint"),
          8,
          reinterpret_cast<const guchar*>(kSecret),
          static_cast<gint>(sizeof(kSecret) - 1));
    }
    return;
  }
  auto text = payload->tracker->ReadOwnedText(payload->generation);
  if (text.has_value()) {
    gtk_selection_data_set_text(selection_data, text->c_str(), static_cast<gint>(text->size()));
    SecureWipe(*text);
  }
}

void OnClipboardClear(GtkClipboard*, gpointer user_data) {
  auto* payload = static_cast<ClipboardPayload*>(user_data);
  if (payload == nullptr) {
    return;
  }
  if (payload->alive && payload->tracker != nullptr) {
    payload->tracker->OnExternalClear(payload->generation);
  }
  delete payload;
}

FileResult<std::vector<uint8_t>> EncodePixbufBoundedPng(
    GdkPixbuf* pixbuf,
    bool grayscale,
    int64_t max_edge_px,
    int64_t max_bytes) {
  if (pixbuf == nullptr || max_edge_px <= 0 || max_bytes <= 0) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  const int src_w = gdk_pixbuf_get_width(pixbuf);
  const int src_h = gdk_pixbuf_get_height(pixbuf);
  auto [dst_w, dst_h] = FitWithinEdge(src_w, src_h, max_edge_px);
  if (dst_w <= 0 || dst_h <= 0) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  GdkPixbuf* working = pixbuf;
  bool unref_working = false;
  if (dst_w != src_w || dst_h != src_h) {
    working = gdk_pixbuf_scale_simple(pixbuf, dst_w, dst_h, GDK_INTERP_BILINEAR);
    if (working == nullptr) {
      return FileResult<std::vector<uint8_t>>::Err("failed");
    }
    unref_working = true;
  }
  const guchar* pixels = gdk_pixbuf_get_pixels(working);
  const int stride = gdk_pixbuf_get_rowstride(working);
  const bool has_alpha = gdk_pixbuf_get_has_alpha(working) == TRUE;
  auto res = EncodeBoundedPng(
      pixels, dst_w, dst_h, stride, has_alpha, grayscale, max_edge_px, max_bytes);
  if (unref_working) {
    guchar* mutable_pixels = gdk_pixbuf_get_pixels(working);
    const size_t total = static_cast<size_t>(stride) * static_cast<size_t>(dst_h);
    SecureWipeBytes(mutable_pixels, total);
    g_object_unref(working);
  }
  return res;
}

}  // namespace

ClipboardOwnershipTracker::~ClipboardOwnershipTracker() {
  WipeOwned();
}

void ClipboardOwnershipTracker::WipeOwned() {
  SecureWipe(text_);
  owns_clipboard_ = false;
  concealed_ = false;
}

std::string ClipboardOwnershipTracker::RecordWrite(std::string text, bool concealed) {
  WipeOwned();
  ++current_generation_;
  text_ = std::move(text);
  concealed_ = concealed;
  owns_clipboard_ = true;
  return std::to_string(current_generation_);
}

void ClipboardOwnershipTracker::OnExternalClear(uint64_t generation) {
  if (generation == current_generation_) {
    WipeOwned();
  }
}

ClipboardClearStatus ClipboardOwnershipTracker::CheckAndClearToken(
    std::string_view token, bool* should_clear_os) {
  if (should_clear_os != nullptr) {
    *should_clear_os = false;
  }
  const auto parsed = ParseToken(token);
  if (!parsed.has_value()) {
    return ClipboardClearStatus::kFailed;
  }
  if (!owns_clipboard_ || *parsed != current_generation_) {
    return ClipboardClearStatus::kOwnerChanged;
  }
  WipeOwned();
  if (should_clear_os != nullptr) {
    *should_clear_os = true;
  }
  return ClipboardClearStatus::kCleared;
}

std::optional<std::string> ClipboardOwnershipTracker::ReadOwnedText(uint64_t generation) const {
  if (!owns_clipboard_ || generation != current_generation_) {
    return std::nullopt;
  }
  return text_;
}

bool ClipboardOwnershipTracker::IsOwnedConcealed(uint64_t generation) const {
  return owns_clipboard_ && generation == current_generation_ && concealed_;
}

LinuxClipboardStore::~LinuxClipboardStore() {
  DetachCallbacks();
}

void LinuxClipboardStore::DetachCallbacks() {
  detached_ = true;
}

FileResult<std::string> LinuxClipboardStore::WriteText(std::string text, bool concealed) {
  if (detached_) {
    SecureWipe(text);
    return FileResult<std::string>::Err("unavailable");
  }
  GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  if (clipboard == nullptr) {
    SecureWipe(text);
    return FileResult<std::string>::Err("unavailable");
  }
  std::string token = tracker_.RecordWrite(std::move(text), concealed);
  auto* payload = new ClipboardPayload{&tracker_, tracker_.current_generation(), true};

  GtkTargetEntry targets[4];
  gint n_targets = 0;
  targets[n_targets++] = {const_cast<gchar*>("UTF8_STRING"), 0, kTargetText};
  targets[n_targets++] = {const_cast<gchar*>("text/plain;charset=utf-8"), 0, kTargetText};
  targets[n_targets++] = {const_cast<gchar*>("TEXT"), 0, kTargetText};
  if (concealed) {
    targets[n_targets++] = {const_cast<gchar*>("x-kde-passwordManagerHint"), 0, kTargetPasswordHint};
  }
  const gboolean ok = gtk_clipboard_set_with_data(
      clipboard, targets, n_targets, OnClipboardGet, OnClipboardClear, payload);
  if (ok != TRUE) {
    bool unused = false;
    tracker_.CheckAndClearToken(token, &unused);
    delete payload;
    return FileResult<std::string>::Err("io");
  }
  return FileResult<std::string>::Ok(std::move(token));
}

ClipboardClearStatus LinuxClipboardStore::ClearIfToken(std::string_view token) {
  bool should_clear_os = false;
  const auto status = tracker_.CheckAndClearToken(token, &should_clear_os);
  if (should_clear_os) {
    GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
    if (clipboard != nullptr) {
      gtk_clipboard_clear(clipboard);
    }
  }
  return status;
}

FileResult<std::vector<uint8_t>> LinuxClipboardStore::ReadImagePng(
    int64_t max_edge_px, int64_t max_bytes) {
  if (max_edge_px <= 0 || max_bytes <= 0) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  if (clipboard == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("unavailable");
  }
  GdkPixbuf* pixbuf = gtk_clipboard_wait_for_image(clipboard);
  if (pixbuf == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("empty");
  }
  auto res = EncodePixbufBoundedPng(pixbuf, false, max_edge_px, max_bytes);
  guchar* pixels = gdk_pixbuf_get_pixels(pixbuf);
  const size_t total = static_cast<size_t>(gdk_pixbuf_get_rowstride(pixbuf)) *
                       static_cast<size_t>(gdk_pixbuf_get_height(pixbuf));
  SecureWipeBytes(pixels, total);
  g_object_unref(pixbuf);
  return res;
}

FileResult<std::vector<uint8_t>> EncodeBoundedPng(
    const uint8_t* pixels,
    int width,
    int height,
    int stride_bytes,
    bool has_alpha,
    bool grayscale,
    int64_t max_edge_px,
    int64_t max_bytes) {
  if (pixels == nullptr || width <= 0 || height <= 0 || stride_bytes <= 0 ||
      max_edge_px <= 0 || max_bytes <= 0) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  if (std::max(width, height) > max_edge_px) {
    return FileResult<std::vector<uint8_t>>::Err("tooLarge");
  }
  const int channels = has_alpha ? 4 : 3;
  std::vector<uint8_t> out;
  PngWriteState state{&out, max_bytes, false};

  png_structp png_ptr = png_create_write_struct(
      PNG_LIBPNG_VER_STRING, nullptr, PngErrorCallback, PngWarningCallback);
  if (png_ptr == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  png_infop info_ptr = png_create_info_struct(png_ptr);
  if (info_ptr == nullptr) {
    png_destroy_write_struct(&png_ptr, nullptr);
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  std::vector<uint8_t> gray_row;
  if (setjmp(png_jmpbuf(png_ptr))) {
    SecureWipe(gray_row);
    SecureWipe(out);
    png_destroy_write_struct(&png_ptr, &info_ptr);
    return FileResult<std::vector<uint8_t>>::Err(state.overflow ? "tooLarge" : "failed");
  }

  png_set_write_fn(png_ptr, &state, PngWriteCallback, PngFlushCallback);
  const int color_type = grayscale
                             ? PNG_COLOR_TYPE_GRAY
                             : (has_alpha ? PNG_COLOR_TYPE_RGB_ALPHA : PNG_COLOR_TYPE_RGB);
  png_set_IHDR(
      png_ptr, info_ptr, static_cast<png_uint_32>(width), static_cast<png_uint_32>(height),
      8, color_type, PNG_INTERLACE_NONE, PNG_COMPRESSION_TYPE_DEFAULT, PNG_FILTER_TYPE_DEFAULT);
  png_write_info(png_ptr, info_ptr);

  if (grayscale) {
    gray_row.resize(static_cast<size_t>(width));
    for (int y = 0; y < height; ++y) {
      const uint8_t* src = pixels + static_cast<size_t>(y) * static_cast<size_t>(stride_bytes);
      for (int x = 0; x < width; ++x) {
        const uint8_t r = src[x * channels];
        const uint8_t g = src[x * channels + 1];
        const uint8_t b = src[x * channels + 2];
        gray_row[static_cast<size_t>(x)] =
            static_cast<uint8_t>((77 * r + 150 * g + 29 * b) >> 8);
      }
      png_write_row(png_ptr, gray_row.data());
    }
    SecureWipe(gray_row);
  } else {
    for (int y = 0; y < height; ++y) {
      const uint8_t* row = pixels + static_cast<size_t>(y) * static_cast<size_t>(stride_bytes);
      png_write_row(png_ptr, const_cast<png_bytep>(row));
    }
  }
  png_write_end(png_ptr, info_ptr);
  png_destroy_write_struct(&png_ptr, &info_ptr);
  return FileResult<std::vector<uint8_t>>::Ok(std::move(out));
}

FileResult<std::vector<uint8_t>> ProcessClipboardImageBytes(
    const std::vector<uint8_t>& raw_bytes,
    int64_t max_edge_px,
    int64_t max_bytes) {
  if (raw_bytes.empty()) {
    return FileResult<std::vector<uint8_t>>::Err("empty");
  }
  if (raw_bytes.size() > kMaxRawImageBytes) {
    return FileResult<std::vector<uint8_t>>::Err("tooLarge");
  }
  GError* err = nullptr;
  GdkPixbufLoader* loader = gdk_pixbuf_loader_new();
  if (loader == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  const gboolean wrote = gdk_pixbuf_loader_write(loader, raw_bytes.data(), raw_bytes.size(), &err);
  if (err != nullptr) {
    g_error_free(err);
    err = nullptr;
  }
  const gboolean closed = gdk_pixbuf_loader_close(loader, &err);
  if (err != nullptr) {
    g_error_free(err);
  }
  if (wrote != TRUE || closed != TRUE) {
    g_object_unref(loader);
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  GdkPixbuf* pixbuf = gdk_pixbuf_loader_get_pixbuf(loader);
  if (pixbuf == nullptr) {
    g_object_unref(loader);
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  auto res = EncodePixbufBoundedPng(pixbuf, false, max_edge_px, max_bytes);
  guchar* pixels = gdk_pixbuf_get_pixels(pixbuf);
  const size_t total = static_cast<size_t>(gdk_pixbuf_get_rowstride(pixbuf)) *
                       static_cast<size_t>(gdk_pixbuf_get_height(pixbuf));
  SecureWipeBytes(pixels, total);
  g_object_unref(loader);
  return res;
}

}  // namespace keeva::linux_host
