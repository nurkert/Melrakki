// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Hands the calls of lib/src/player_channel.dart to GStreamer. Three kinds of
// threads meet here:
// - the main thread, with Flutter's channels and with every Player's fields
//   that are not named otherwise,
// - one worker for each player, on which every call runs that can wait for
//   bytes; on the main thread it would wait for itself,
// - GStreamer's own, which ask for bytes and hand over pictures.
#include "include/app_player/player_plugin.h"

#include <gst/app/gstappsink.h>
#include <gst/app/gstappsrc.h>
#include <gst/gst.h>
#include <gst/video/video.h>

#include <atomic>
#include <cstring>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <vector>

// The picture that Flutter draws.
G_DECLARE_FINAL_TYPE(PlayerTexture, player_texture, PLAYER, TEXTURE, FlPixelBufferTexture)

struct _PlayerTexture {
  FlPixelBufferTexture parent;
  std::mutex* lock;
  // The raster thread reads `shown` while the decoder fills `next`.
  std::vector<uint8_t>* next;
  std::vector<uint8_t>* shown;
  uint32_t width, height, shown_width, shown_height;
  bool fresh;
};

G_DEFINE_TYPE(PlayerTexture, player_texture, fl_pixel_buffer_texture_get_type())

// On the raster thread. Flutter goes on reading `shown` after the return, up to
// the next call, so nothing else may swap or change it.
static gboolean copy_pixels(FlPixelBufferTexture* base, const uint8_t** out, uint32_t* width,
                            uint32_t* height, GError**) {
  auto* self = PLAYER_TEXTURE(base);
  std::lock_guard<std::mutex> guard(*self->lock);
  if (self->fresh) {
    std::swap(self->next, self->shown);
    self->shown_width = self->width;
    self->shown_height = self->height;
    self->fresh = false;
  }
  static const uint8_t nothing[4] = {0, 0, 0, 0};
  bool empty = self->shown->empty();
  *out = empty ? nothing : self->shown->data();
  *width = empty ? 1 : self->shown_width;
  *height = empty ? 1 : self->shown_height;
  return TRUE;
}

static void player_texture_finalize(GObject* object) {
  auto* self = PLAYER_TEXTURE(object);
  delete self->lock;
  delete self->next;
  delete self->shown;
  G_OBJECT_CLASS(player_texture_parent_class)->finalize(object);
}

static void player_texture_class_init(PlayerTextureClass* type) {
  FL_PIXEL_BUFFER_TEXTURE_CLASS(type)->copy_pixels = copy_pixels;
  G_OBJECT_CLASS(type)->finalize = player_texture_finalize;
}

static void player_texture_init(PlayerTexture* self) {
  self->lock = new std::mutex;
  self->next = new std::vector<uint8_t>;
  self->shown = new std::vector<uint8_t>;
}

// Memory of GStreamer's usual kind, but no more than a limit in one piece, nor
// in all pieces together. A decoder asks for the memory of a picture once it
// knows its size and before anything is written, so a film that lies about its
// size, or changes it, is stopped here before it costs anything.
G_DECLARE_FINAL_TYPE(PictureMemory, picture_memory, PICTURE, MEMORY, GstAllocator)

struct _PictureMemory {
  GstAllocator parent;
};

G_DEFINE_TYPE(PictureMemory, picture_memory, GST_TYPE_ALLOCATOR)

static GstMemory* picture_memory_alloc(GstAllocator* base, gsize size,
                                       GstAllocationParams* params);

static void picture_memory_class_init(PictureMemoryClass* type) {
  GST_ALLOCATOR_CLASS(type)->alloc = picture_memory_alloc;
}

static void picture_memory_init(PictureMemory* self) {
  GST_ALLOCATOR(self)->mem_type = GST_ALLOCATOR_SYSMEM;
}

namespace {

FlMethodChannel* channel;
FlTextureRegistrar* textures;

// Runs a function on the main thread.
template <typename F>
void on_main(F function) {
  g_idle_add_full(
      G_PRIORITY_DEFAULT,
      [](gpointer data) -> gboolean {
        std::unique_ptr<F> f(static_cast<F*>(data));
        (*f)();
        return G_SOURCE_REMOVE;
      },
      new F(std::move(function)), nullptr);
}

// Whether a part of GStreamer could lead away from the bytes we give it: some
// files name another place that is to be played instead, on the disk or in the
// network. Then the sender would learn who reads it, and when.
bool leads_away(GstPluginFeature* feature) {
  if (!GST_IS_ELEMENT_FACTORY(feature)) return false;
  auto* factory = GST_ELEMENT_FACTORY(feature);
  if (gst_element_factory_get_uri_type(factory) == GST_URI_SRC)
    return !g_str_equal(gst_plugin_feature_get_name(feature), "appsrc");
  const gchar* kind = gst_element_factory_get_metadata(factory, GST_ELEMENT_METADATA_KLASS);
  // Lists such as HLS, and everything that talks to somebody.
  return kind && (strstr(kind, "Adaptive") || strstr(kind, "Network"));
}

// libvpx takes the memory for VP8 itself, where nobody can limit it, so
// FFmpeg's decoder is used. For VP9 it asks for ours.
bool has_other_vp8 = false;
bool is_unlimited(GstPluginFeature* feature) {
  return has_other_vp8 && g_str_equal(gst_plugin_feature_get_name(feature), "vp8dec");
}

bool is_unwanted(GstPluginFeature* feature) { return leads_away(feature) || is_unlimited(feature); }

// For this process only; the list on the disk stays as it is.
void choose_parts() {
  GstRegistry* parts = gst_registry_get();
  g_autoptr(GstPluginFeature) other = gst_registry_lookup_feature(parts, "avdec_vp8");
  has_other_vp8 = other != nullptr;
  // A part comes back when the library it is in is loaded for another one.
  g_signal_connect(parts, "feature-added",
                   G_CALLBACK(+[](GstRegistry* all, GstPluginFeature* feature, gpointer) {
                     if (is_unwanted(feature)) gst_registry_remove_feature(all, feature);
                   }),
                   nullptr);
  GList* found = gst_registry_feature_filter(
      parts, [](GstPluginFeature* feature, gpointer) -> gboolean { return is_unwanted(feature); },
      FALSE, nullptr);
  for (GList* item = found; item; item = item->next)
    gst_registry_remove_feature(parts, GST_PLUGIN_FEATURE(item->data));
  gst_plugin_feature_list_free(found);
}

// One picture of 40 million pixels, the most that lib/src/media_player.dart
// allows: with 10 bits a colour as decoders make it, and in the four bytes a
// pixel that are shown.
constexpr gsize kLargestDecoded = 122 * 1000 * 1000;
constexpr gsize kLargestShown = 162 * 1000 * 1000;
// All pictures of a film of which only the first one is wanted, which happens
// without anybody asking for it, and those of all films together. Enough for
// 8K. Smaller pieces do not count.
constexpr gsize kMostForOne = 512 * 1000 * 1000;
constexpr gsize kMostTogether = 1200 * 1000 * 1000;
constexpr gsize kSmall = 256 * 1024;
std::atomic<gsize> memory_in_use{0};

int64_t number(FlValue* map, const char* key) {
  FlValue* value = fl_value_lookup_string(map, key);
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_INT ? fl_value_get_int(value) : 0;
}

struct Player;

// How much a film has taken, for the threads of GStreamer. They must not hold
// the player, which ends on the main thread.
struct Appetite {
  std::weak_ptr<Player> player;
  // Only its first picture is wanted.
  bool is_preview = false;
  std::atomic<bool> too_large{false};
  // The memory of its pictures, as far as `current` was known.
  std::atomic<gsize> memory{0};

  // Nothing goes on after this, and the error that follows is told as this one.
  void refuse();
};

// For which film this thread of GStreamer works, and whether it makes a picture
// ready to be shown instead of decoding it. FFmpeg's own threads have none.
struct Work {
  std::shared_ptr<Appetite> film;
  bool shows = false;
};
thread_local Work current;

struct Player : std::enable_shared_from_this<Player> {
  static constexpr int kMostThreads = 4;
  // 4K, also the wider one of the cinema.
  static constexpr int64_t kMostWithThreads = 4096 * 2304;

  // The least that is asked for at a time.
  static constexpr guint64 kPiece = 256 * 1024;

  int64_t id = 0;
  guint64 length = 0;
  // How large a picture may be, and the longest side of a small one or 0.
  int64_t largest_side = 0, most_pixels = 0, longest = 0;
  std::atomic<bool> odd_sound{false}, ending{false};
  GstElement* playbin = nullptr;
  PlayerTexture* texture = nullptr;
  guint watch = 0;
  bool ready = false, closed = false, has_picture = false;
  int turns = 0;

  // Only on the worker.
  double speed = 1;
  GThreadPool* worker = nullptr;

  const std::shared_ptr<Appetite> appetite = std::make_shared<Appetite>();

  // Under the lock: the source is set by GStreamer's threads, `offset` is
  // where it reads on, and `turn` changes with every jump, so late answers are
  // dropped. `piece` is the part of the file read last: the MP4 reader asks
  // for a few bytes at a time and wants exactly as many as it asked for.
  std::mutex lock;
  GstElement* source = nullptr;
  guint64 offset = 0, piece_at = 0;
  guint wanted = 0;
  std::vector<uint8_t> piece;
  // The way into FFmpeg's decoders of pictures.
  std::vector<GstPad*> threaded;
  int turn = 0;
  bool asked = false, over = false;

  struct Job {
    std::shared_ptr<Player> player;
    std::function<void()> task;
  };

  void work(std::function<void()> task) {
    g_thread_pool_push(worker, new Job{shared_from_this(), std::move(task)}, nullptr);
  }

  static void run_job(gpointer data, gpointer) {
    auto* job = static_cast<Job*>(data);
    job->task();
    // The last reference has to go on the main thread.
    on_main([job] { delete job; });
  }

  void send(const char* method, const std::map<std::string, int64_t>& values = {},
            const char* reason = nullptr) {
    if (closed) return;
    g_autoptr(FlValue) arguments = fl_value_new_map();
    fl_value_set_string_take(arguments, "id", fl_value_new_int(id));
    for (auto& [key, value] : values)
      fl_value_set_string_take(arguments, key.c_str(), fl_value_new_int(value));
    if (reason) fl_value_set_string_take(arguments, "reason", fl_value_new_string(reason));
    fl_method_channel_invoke_method(channel, method, arguments, nullptr, nullptr, nullptr);
  }

  void fail(const char* reason) {
    send("failed", {}, appetite->too_large ? "unsupported" : reason);
  }

  // On GStreamer's threads.
  void need(guint size) {
    {
      std::lock_guard<std::mutex> guard(lock);
      wanted = size == G_MAXUINT || size == 0 ? 64 * 1024 : size;
    }
    feed();
  }

  // Hands out what was asked for, or asks Dart for it first. On any thread.
  void feed() {
    GstElement* target;
    GstBuffer* buffer = nullptr;
    {
      std::lock_guard<std::mutex> guard(lock);
      if (!source || wanted == 0 || asked) return;
      guint64 end = MIN(offset + wanted, length);
      if (over) end = offset;
      if (offset < end) {
        if (offset < piece_at || end > piece_at + piece.size()) {
          asked = true;
          guint64 from = offset;
          guint64 count = MIN(MAX(end - offset, kPiece), length - offset);
          int now = turn;
          std::weak_ptr<Player> weak = weak_from_this();
          on_main([weak, from, count, now] {
            if (auto self = weak.lock()) self->ask(from, count, now);
          });
          return;
        }
        buffer = gst_buffer_new_memdup(piece.data() + (offset - piece_at), end - offset);
        GST_BUFFER_OFFSET(buffer) = offset;
        offset = end;
      }
      wanted = 0;
      target = GST_ELEMENT(gst_object_ref(source));
    }
    // Not under the lock: this may ask for more at once.
    if (buffer)
      gst_app_src_push_buffer(GST_APP_SRC(target), buffer);
    else
      gst_app_src_end_of_stream(GST_APP_SRC(target));
    gst_object_unref(target);
  }

  // On GStreamer's threads or the worker.
  void jump(guint64 to) {
    std::lock_guard<std::mutex> guard(lock);
    offset = to;
    turn++;
    asked = false;
    wanted = 0;
  }

  void ask(guint64 from, guint64 count, int now) {
    if (closed) return;
    struct Call {
      std::weak_ptr<Player> player;
      guint64 from, count;
      int turn;
    };
    g_autoptr(FlValue) arguments = fl_value_new_map();
    fl_value_set_string_take(arguments, "id", fl_value_new_int(id));
    fl_value_set_string_take(arguments, "start", fl_value_new_int(from));
    fl_value_set_string_take(arguments, "length", fl_value_new_int(count));
    fl_method_channel_invoke_method(
        channel, "read", arguments, nullptr,
        [](GObject* object, GAsyncResult* result, gpointer data) {
          std::unique_ptr<Call> call(static_cast<Call*>(data));
          g_autoptr(FlMethodResponse) response =
              fl_method_channel_invoke_method_finish(FL_METHOD_CHANNEL(object), result, nullptr);
          FlValue* value = response ? fl_method_response_get_result(response, nullptr) : nullptr;
          if (auto self = call->player.lock())
            self->answer(value, call->from, call->count, call->turn);
        },
        new Call{weak_from_this(), from, count, now});
  }

  void answer(FlValue* value, guint64 from, guint64 count, int asked_in) {
    // Dart gives all of it or nothing, and says why itself.
    bool good = value && fl_value_get_type(value) == FL_VALUE_TYPE_UINT8_LIST &&
                fl_value_get_length(value) == count;
    {
      std::lock_guard<std::mutex> guard(lock);
      if (asked_in != turn || !source) return;
      asked = false;
      if (good) {
        const uint8_t* bytes = fl_value_get_uint8_list(value);
        piece.assign(bytes, bytes + count);
        piece_at = from;
      } else {
        over = true;
      }
    }
    feed();
  }

  // On GStreamer's threads.
  GstFlowReturn show(GstSample* sample) {
    GstVideoInfo info;
    GstVideoFrame frame;
    if (!gst_video_info_from_caps(&info, gst_sample_get_caps(sample)) ||
        !gst_video_frame_map(&frame, &info, gst_sample_get_buffer(sample), GST_MAP_READ))
      return GST_FLOW_ERROR;
    {
      std::lock_guard<std::mutex> guard(*texture->lock);
      size_t row = 4 * static_cast<size_t>(info.width);
      try {
        texture->next->resize(row * info.height);
      } catch (const std::bad_alloc&) {
        // Nothing may be thrown through GStreamer.
        gst_video_frame_unmap(&frame);
        return GST_FLOW_ERROR;
      }
      auto* from = static_cast<const uint8_t*>(GST_VIDEO_FRAME_PLANE_DATA(&frame, 0));
      for (int y = 0; y < info.height; y++)
        memcpy(texture->next->data() + y * row, from + y * GST_VIDEO_FRAME_PLANE_STRIDE(&frame, 0),
               row);
      texture->width = info.width;
      texture->height = info.height;
      texture->fresh = true;
    }
    gst_video_frame_unmap(&frame);
    std::weak_ptr<Player> weak = weak_from_this();
    on_main([weak] {
      auto self = weak.lock();
      if (!self || self->closed) return;
      fl_texture_registrar_mark_texture_frame_available(textures, FL_TEXTURE(self->texture));
      if (self->has_picture) return;
      self->has_picture = true;
      self->send("picture");
    });
    return GST_FLOW_OK;
  }

  // False if a part of GStreamer is not installed.
  bool open(bool muted) {
    texture = PLAYER_TEXTURE(g_object_new(player_texture_get_type(), nullptr));
    fl_texture_registrar_register_texture(textures, FL_TEXTURE(texture));
    worker = g_thread_pool_new(run_job, nullptr, 1, FALSE, nullptr);
    // Not playbin3: with damaged files this one is far more reliable in the
    // versions we support. player_test.dart tries many of them.
    playbin = gst_element_factory_make("playbin", nullptr);
    GstElement* video = gst_element_factory_make("appsink", nullptr);
    // Keeps the pitch when the speed changes.
    GstElement* pitch = gst_element_factory_make("scaletempo", nullptr);
    if (playbin) gst_object_ref_sink(playbin);
    if (!playbin || !video || !pitch) {
      if (video) gst_object_unref(gst_object_ref_sink(video));
      if (pitch) gst_object_unref(gst_object_ref_sink(pitch));
      return false;
    }

    g_autoptr(GstPad) sound = gst_element_get_static_pad(pitch, "sink");
    gst_pad_add_probe(sound, GST_PAD_PROBE_TYPE_DATA_DOWNSTREAM, check_sound, this, nullptr);

    g_autoptr(GstCaps) caps =
        gst_caps_from_string("video/x-raw,format=RGBA,pixel-aspect-ratio=1/1");
    // GStreamer then makes it small and keeps its shape.
    if (longest > 0)
      gst_caps_set_simple(caps, "width", GST_TYPE_INT_RANGE, 1, static_cast<int>(longest),
                          "height", GST_TYPE_INT_RANGE, 1, static_cast<int>(longest), nullptr);
    g_object_set(video, "caps", caps, "max-buffers", 2, nullptr);
    GstAppSinkCallbacks callbacks = {};
    callbacks.new_preroll = [](GstAppSink* sink, gpointer self) {
      g_autoptr(GstSample) sample = gst_app_sink_pull_preroll(sink);
      return sample ? static_cast<Player*>(self)->show(sample) : GST_FLOW_EOS;
    };
    callbacks.new_sample = [](GstAppSink* sink, gpointer self) {
      g_autoptr(GstSample) sample = gst_app_sink_pull_sample(sink);
      return sample ? static_cast<Player*>(self)->show(sample) : GST_FLOW_EOS;
    };
    gst_app_sink_set_callbacks(GST_APP_SINK(video), &callbacks, this, nullptr);

    g_object_set(playbin, "uri", "appsrc://", "video-sink", video, "audio-filter", pitch, nullptr);
    // Sound and pictures only: no subtitles, and never a file as a buffer.
    gst_util_set_object_arg(G_OBJECT(playbin), "flags", "video+audio+soft-volume");
    if (muted) {
      GstElement* none = gst_element_factory_make("fakesink", nullptr);
      if (none) {
        g_object_set(none, "sync", TRUE, nullptr);
        g_object_set(playbin, "audio-sink", none, nullptr);
      }
    }
    g_signal_connect(playbin, "source-setup", G_CALLBACK(set_up_source), this);
    g_signal_connect(playbin, "deep-element-added", G_CALLBACK(watch_part), this);
    g_autoptr(GstBus) bus = gst_element_get_bus(playbin);
    // On the thread that has the error: FFmpeg's own ones have no `current`.
    gst_bus_set_sync_handler(
        bus,
        [](GstBus*, GstMessage* message, gpointer self) {
          if (GST_MESSAGE_TYPE(message) == GST_MESSAGE_ERROR) {
            g_autoptr(GError) error = nullptr;
            gst_message_parse_error(message, &error, nullptr);
            if (error->domain == GST_RESOURCE_ERROR) static_cast<Player*>(self)->appetite->refuse();
          }
          return GST_BUS_PASS;
        },
        this, nullptr);
    watch = gst_bus_add_watch(
        bus,
        [](GstBus*, GstMessage* message, gpointer self) {
          return static_cast<Player*>(self)->message(message);
        },
        this);
    set_state(GST_STATE_PAUSED);
    return true;
  }

  static void set_up_source(GstElement*, GstElement* source, gpointer data) {
    auto* self = static_cast<Player*>(data);
    bool is_first;
    {
      std::lock_guard<std::mutex> guard(self->lock);
      is_first = !self->source;
      if (is_first && GST_IS_APP_SRC(source))
        self->source = GST_ELEMENT(gst_object_ref(source));
      else
        is_first = false;
    }
    if (!is_first) {
      // The file leads somewhere, if only to itself.
      std::weak_ptr<Player> weak = self->weak_from_this();
      on_main([weak] {
        if (auto player = weak.lock()) player->fail("damaged");
      });
      return;
    }
    g_object_set(source, "size", static_cast<gint64>(self->length), "stream-type",
                 GST_APP_STREAM_TYPE_RANDOM_ACCESS, "format", GST_FORMAT_BYTES, nullptr);
    GstAppSrcCallbacks calls = {};
    calls.need_data = [](GstAppSrc*, guint size, gpointer s) {
      static_cast<Player*>(s)->need(size);
    };
    calls.seek_data = [](GstAppSrc*, guint64 to, gpointer s) -> gboolean {
      static_cast<Player*>(s)->jump(to);
      return TRUE;
    };
    gst_app_src_set_callbacks(GST_APP_SRC(source), &calls, self, nullptr);
  }

  // On GStreamer's threads, for each part that joins.
  static void watch_part(GstBin*, GstBin*, GstElement* element, gpointer data) {
    GstElementFactory* factory = gst_element_get_factory(element);
    if (!factory) return;
    auto* self = static_cast<Player*>(data);
    bool decodes = gst_element_factory_list_is_type(factory, GST_ELEMENT_FACTORY_TYPE_DECODER);
    const gchar* kind = gst_element_factory_get_metadata(factory, GST_ELEMENT_METADATA_KLASS);
    if (!decodes && !(kind && strstr(kind, "Filter") && strstr(kind, "Video"))) return;
    g_autoptr(GstPad) input = gst_element_get_static_pad(element, "sink");
    g_autoptr(GstPad) output = gst_element_get_static_pad(element, "src");
    auto type = static_cast<GstPadProbeType>(GST_PAD_PROBE_TYPE_EVENT_DOWNSTREAM |
                                             GST_PAD_PROBE_TYPE_BUFFER);
    if (input)
      gst_pad_add_probe(input, type, decodes ? begin_decoding : begin_showing, data, nullptr);
    if (!decodes) return;
    if (output) gst_pad_add_probe(output, type, check_size, data, nullptr);
    std::lock_guard<std::mutex> guard(self->lock);
    if (input && g_object_class_find_property(G_OBJECT_GET_CLASS(element), "max-threads"))
      self->threaded.push_back(GST_PAD(gst_object_ref(input)));
  }

  static GstPadProbeReturn begin_decoding(GstPad* pad, GstPadProbeInfo* info, gpointer data) {
    auto* self = static_cast<Player*>(data);
    current = {self->appetite, false};
    return check_size(pad, info, data);
  }

  static GstPadProbeReturn begin_showing(GstPad*, GstPadProbeInfo*, gpointer data) {
    current = {static_cast<Player*>(data)->appetite, true};
    return GST_PAD_PROBE_OK;
  }

  // Left alone, a decoder takes a thread for each processor, and each of
  // FFmpeg's holds a picture. Before it learns the size, and so in time.
  void limit_threads(GstElement* decoder, int64_t pixels) {
    // Of a large film each picture counts, and for one a second thread is idle.
    bool one = longest > 0 || pixels > kMostWithThreads;
    int threads = one ? 1 : MIN(static_cast<int>(g_get_num_processors()), kMostThreads);
    for (const char* name : {"max-threads", "threads", "n-threads"})
      if (g_object_class_find_property(G_OBJECT_GET_CLASS(decoder), name))
        gst_util_set_object_arg(G_OBJECT(decoder), name, std::to_string(threads).c_str());
  }

  // Looks at the size of a picture before the decoder does, and once more behind
  // it, because a file can say one and hold another.
  static GstPadProbeReturn check_size(GstPad* pad, GstPadProbeInfo* info, gpointer data) {
    auto* self = static_cast<Player*>(data);
    // Not only the format: GStreamer keeps it on the pad, and whoever is linked
    // to that a moment later finds it there. The pictures would go on.
    if (GST_PAD_PROBE_INFO_TYPE(info) & GST_PAD_PROBE_TYPE_BUFFER)
      return self->appetite->too_large || self->ending ? GST_PAD_PROBE_DROP : GST_PAD_PROBE_OK;
    GstEvent* event = GST_PAD_PROBE_INFO_EVENT(info);
    if (GST_EVENT_TYPE(event) != GST_EVENT_CAPS) return GST_PAD_PROBE_OK;
    GstCaps* caps = nullptr;
    gst_event_parse_caps(event, &caps);
    const GstStructure* format = gst_caps_get_structure(caps, 0);
    int width = 0, height = 0;
    gst_structure_get_int(format, "width", &width);
    gst_structure_get_int(format, "height", &height);
    int64_t pixels = static_cast<int64_t>(width) * height;
    if (width <= self->largest_side && height <= self->largest_side &&
        pixels <= self->most_pixels) {
      g_autoptr(GstElement) decoder =
          GST_PAD_IS_SINK(pad) ? gst_pad_get_parent_element(pad) : nullptr;
      if (decoder) self->limit_threads(decoder, pixels);
      return GST_PAD_PROBE_OK;
    }
    self->appetite->refuse();
    return GST_PAD_PROBE_DROP;
  }

  // On GStreamer's threads. A file can name any rate and any number of channels.
  // What keeps the pitch gets only usual ones, and no sound before the format
  // and the segment, which says the speed. After a refusal it gets nothing.
  static GstPadProbeReturn check_sound(GstPad* pad, GstPadProbeInfo* info, gpointer data) {
    auto* self = static_cast<Player*>(data);
    const char* reason = nullptr;
    if (GST_PAD_PROBE_INFO_TYPE(info) & GST_PAD_PROBE_TYPE_EVENT_DOWNSTREAM) {
      GstEvent* event = GST_PAD_PROBE_INFO_EVENT(info);
      if (GST_EVENT_TYPE(event) != GST_EVENT_CAPS) return GST_PAD_PROBE_OK;
      GstCaps* caps = nullptr;
      gst_event_parse_caps(event, &caps);
      const GstStructure* format = gst_caps_get_structure(caps, 0);
      int rate = 0, channels = 0;
      gst_structure_get_int(format, "rate", &rate);
      gst_structure_get_int(format, "channels", &channels);
      if (rate < 4000 || rate > 384000 || channels < 1 || channels > 8) reason = "unsupported";
    } else {
      if (self->odd_sound) return GST_PAD_PROBE_DROP;
      g_autoptr(GstEvent) caps = gst_pad_get_sticky_event(pad, GST_EVENT_CAPS, 0);
      g_autoptr(GstEvent) segment = gst_pad_get_sticky_event(pad, GST_EVENT_SEGMENT, 0);
      if (!caps || !segment) reason = "damaged";
    }
    if (!reason) return GST_PAD_PROBE_OK;
    if (!self->odd_sound.exchange(true)) {
      std::weak_ptr<Player> weak = self->weak_from_this();
      on_main([weak, reason] {
        if (auto player = weak.lock()) player->fail(reason);
      });
    }
    return GST_PAD_PROBE_DROP;
  }

  void set_state(GstState state) {
    work([this, state] {
      if (gst_element_set_state(playbin, state) == GST_STATE_CHANGE_FAILURE)
        // The bus knows more, if it is not only the state.
        on_main([self = shared_from_this()] { self->fail("damaged"); });
    });
  }

  // On the main thread, in the order in which GStreamer sent them.
  gboolean message(GstMessage* message) {
    switch (GST_MESSAGE_TYPE(message)) {
      case GST_MESSAGE_ERROR: {
        g_autoptr(GError) error = nullptr;
        gst_message_parse_error(message, &error, nullptr);
        fail(reason_of(error));
        break;
      }
      case GST_MESSAGE_ELEMENT: {
        // Otherwise only the sound of a video would play.
        const GstStructure* what = gst_message_get_structure(message);
        const GstCaps* caps = nullptr;
        if (what && gst_structure_has_name(what, "missing-plugin") &&
            gst_structure_get(what, "detail", GST_TYPE_CAPS, &caps, nullptr) && caps) {
          bool is_video = !gst_caps_is_empty(caps) && !gst_caps_is_any(caps) &&
                          g_str_has_prefix(
                              gst_structure_get_name(gst_caps_get_structure(caps, 0)), "video/");
          gst_caps_unref(const_cast<GstCaps*>(caps));
          if (is_video) fail("unsupported");
        }
        break;
      }
      case GST_MESSAGE_TAG: {
        g_autoptr(GstTagList) tags = nullptr;
        gst_message_parse_tag(message, &tags);
        g_autofree gchar* turn = nullptr;
        if (gst_tag_list_get_string(tags, GST_TAG_IMAGE_ORIENTATION, &turn) &&
            g_str_has_prefix(turn, "rotate-"))
          turns = (atoi(turn + strlen("rotate-")) / 90) % 4;
        break;
      }
      case GST_MESSAGE_EOS:
        send("ended");
        break;
      case GST_MESSAGE_ASYNC_DONE:
        if (!ready) {
          ready = true;
          work([this] {
            gint64 duration = -1;
            if (!gst_element_query_duration(playbin, GST_FORMAT_TIME, &duration)) duration = -1;
            on_main([self = shared_from_this(), duration] { self->tell_ready(duration); });
            if (speed != 1) apply(-1);
          });
        }
        break;
      default:
        break;
    }
    return G_SOURCE_CONTINUE;
  }

  void tell_ready(gint64 duration) {
    int64_t width, height;
    {
      std::lock_guard<std::mutex> guard(*texture->lock);
      width = texture->width;
      height = texture->height;
    }
    if (turns % 2) std::swap(width, height);
    send("ready", {{"ms", duration < 0 ? -1 : duration / GST_MSECOND},
                   {"width", width},
                   {"height", height},
                   {"turns", turns}});
  }

  // Only the kind: a text could say something about the file.
  static const char* reason_of(const GError* error) {
    if (g_error_matches(error, GST_STREAM_ERROR, GST_STREAM_ERROR_CODEC_NOT_FOUND) ||
        g_error_matches(error, GST_CORE_ERROR, GST_CORE_ERROR_MISSING_PLUGIN))
      return "unsupported";
    if (g_error_matches(error, GST_STREAM_ERROR, GST_STREAM_ERROR_TYPE_NOT_FOUND))
      return "unrecognized";
    return "damaged";
  }

  // On the worker.
  int64_t position() {
    gint64 now = 0;
    gst_element_query_position(playbin, GST_FORMAT_TIME, &now);
    return now / GST_MSECOND;
  }

  // On the worker. GStreamer sets speed and position with the same call.
  void apply(int64_t milliseconds) {
    if (milliseconds < 0) milliseconds = position();
    gst_element_seek(playbin, speed, GST_FORMAT_TIME,
                     static_cast<GstSeekFlags>(GST_SEEK_FLAG_FLUSH | GST_SEEK_FLAG_ACCURATE),
                     GST_SEEK_TYPE_SET, milliseconds * GST_MSECOND, GST_SEEK_TYPE_NONE, 0);
  }

  // The newest picture, not turned.
  FlValue* pixels() {
    std::lock_guard<std::mutex> guard(*texture->lock);
    // Only the raster thread may swap: it reads `shown` without the lock.
    bool fresh = texture->fresh;
    const std::vector<uint8_t>& newest = fresh ? *texture->next : *texture->shown;
    if (newest.empty()) return fl_value_new_null();
    uint32_t width = fresh ? texture->width : texture->shown_width;
    uint32_t height = fresh ? texture->height : texture->shown_height;
    FlValue* map = fl_value_new_map();
    fl_value_set_string_take(map, "width", fl_value_new_int(width));
    fl_value_set_string_take(map, "height", fl_value_new_int(height));
    fl_value_set_string_take(map, "row", fl_value_new_int(4 * width));
    fl_value_set_string_take(map, "isBgra", fl_value_new_bool(FALSE));
    fl_value_set_string_take(map, "pixels", fl_value_new_uint8_list(newest.data(), newest.size()));
    return map;
  }

  // Calls `done` on the main thread once GStreamer has stopped. Until then the
  // job holds the player, so that its callbacks stay valid.
  void close(std::function<void()> done) {
    if (watch) g_source_remove(watch);
    watch = 0;
    closed = true;
    GstElement* target = nullptr;
    {
      // Ends a read that nobody answers any more.
      std::lock_guard<std::mutex> guard(lock);
      over = true;
      if (source) target = GST_ELEMENT(gst_object_ref(source));
    }
    if (target) {
      gst_app_src_end_of_stream(GST_APP_SRC(target));
      gst_object_unref(target);
    }
    work([this, done] {
      settle();
      if (playbin) gst_element_set_state(playbin, GST_STATE_NULL);
      on_main(done);
    });
  }

  // On the worker. When it stops, FFmpeg's plugin waits for its threads while it
  // holds a lock that they need to say that they got no memory: for ever. So
  // they come to rest first, as before a jump.
  void settle() {
    ending = true;
    std::vector<GstPad*> pads;
    {
      std::lock_guard<std::mutex> guard(lock);
      pads.swap(threaded);
    }
    for (GstPad* pad : pads) {
      gst_pad_send_event(pad, gst_event_new_flush_start());
      gst_pad_send_event(pad, gst_event_new_flush_stop(TRUE));
      gst_object_unref(pad);
    }
  }

  ~Player() {
    for (GstPad* pad : threaded) gst_object_unref(pad);
    gst_clear_object(&source);
    gst_clear_object(&playbin);
    if (worker) g_thread_pool_free(worker, FALSE, FALSE);
    fl_texture_registrar_unregister_texture(textures, FL_TEXTURE(texture));
    g_clear_object(&texture);
  }
};

void Appetite::refuse() {
  if (too_large.exchange(true)) return;
  on_main([weak = player] {
    if (auto found = weak.lock()) found->fail("unsupported");
  });
}

std::map<int64_t, std::shared_ptr<Player>> players;

// GStreamer's memory in this process comes from PictureMemory from here on.
void limit_memory() {
  auto* limited = g_object_new(picture_memory_get_type(), nullptr);
  gst_allocator_set_default(GST_ALLOCATOR(gst_object_ref_sink(limited)));
}

void respond(FlMethodCall* call, FlValue* result) {
  fl_method_call_respond_success(call, result, nullptr);
}

void reset(FlMethodCall* call) {
  for (auto& [id, player] : players) player->close([] {});
  players.clear();
  g_autoptr(FlValue) reads_ogg = fl_value_new_bool(TRUE);
  respond(call, reads_ogg);
}

void open(FlMethodCall* call, FlValue* arguments, int64_t id) {
  auto player = std::make_shared<Player>();
  player->id = id;
  player->length = MAX(0, number(arguments, "length"));
  player->largest_side = number(arguments, "largestSide");
  player->most_pixels = number(arguments, "mostPixels");
  player->longest = number(arguments, "longest");
  player->appetite->player = player;
  player->appetite->is_preview = player->longest > 0;
  FlValue* muted = fl_value_lookup_string(arguments, "muted");
  if (!player->open(muted && fl_value_get_bool(muted))) return respond(call, nullptr);
  players[id] = player;
  g_autoptr(FlValue) texture = fl_value_new_int(fl_texture_get_id(FL_TEXTURE(player->texture)));
  respond(call, texture);
}

// Once GStreamer has started.
void handle(FlMethodCall* call) {
  const std::string method = fl_method_call_get_name(call);
  if (method == "reset") return reset(call);
  FlValue* arguments = fl_method_call_get_args(call);
  int64_t id = number(arguments, "id");
  if (method == "open") return open(call, arguments, id);
  auto found = players.find(id);
  if (found == players.end()) return respond(call, nullptr);
  std::shared_ptr<Player> player = found->second;
  if (method == "play") {
    player->set_state(GST_STATE_PLAYING);
  } else if (method == "pause") {
    player->set_state(GST_STATE_PAUSED);
  } else if (method == "mute") {
    gboolean mute = fl_value_get_bool(fl_value_lookup_string(arguments, "value"));
    Player* self = player.get();
    player->work([self, mute] { g_object_set(self->playbin, "mute", mute, nullptr); });
  } else if (method == "speed") {
    double speed = fl_value_get_float(fl_value_lookup_string(arguments, "value"));
    bool ready = player->ready;
    Player* self = player.get();
    player->work([self, speed, ready] {
      self->speed = speed;
      if (ready) self->apply(-1);
    });
  } else if (method == "picture") {
    g_autoptr(FlValue) picture = player->pixels();
    return respond(call, picture);
  } else if (method == "seek" || method == "position") {
    int64_t to = method == "seek" ? number(arguments, "ms") : -1;
    g_object_ref(call);
    Player* self = player.get();
    player->work([self, call, to] {
      if (to >= 0) {
        self->apply(to);
        // Until it is there, the old position would be told.
        gst_element_get_state(self->playbin, nullptr, nullptr, 2 * GST_SECOND);
      }
      int64_t now = self->position();
      on_main([call, now] {
        g_autoptr(FlValue) result = fl_value_new_int(now);
        respond(call, result);
        g_object_unref(call);
      });
    });
    return;
  } else if (method == "close") {
    players.erase(found);
    g_object_ref(call);
    return player->close([call] {
      respond(call, nullptr);
      g_object_unref(call);
    });
  }
  respond(call, nullptr);
}

// The first start after an installation looks at every part of GStreamer, which
// can take seconds. So it runs beside the interface, and calls wait for it.
enum class Start { kNone, kRunning, kDone };
Start start = Start::kNone;
std::vector<FlMethodCall*> early;

void on_call(FlMethodChannel*, FlMethodCall* call, gpointer) {
  if (start == Start::kDone) return handle(call);
  early.push_back(FL_METHOD_CALL(g_object_ref(call)));
  if (start == Start::kRunning) return;
  start = Start::kRunning;
  g_thread_unref(g_thread_new(
      "player-start",
      [](gpointer) -> gpointer {
        gst_init_check(nullptr, nullptr, nullptr);
        choose_parts();
        limit_memory();
        // Its messages can say something about a file.
        gst_debug_remove_log_function(gst_debug_log_default);
        for (const char* part : {"GStreamer", "GStreamer-App", "GStreamer-Audio", "GStreamer-Base",
                                 "GStreamer-PbUtils", "GStreamer-Tag", "GStreamer-Video"}) {
          g_log_set_handler(
              part,
              static_cast<GLogLevelFlags>(G_LOG_LEVEL_MASK | G_LOG_FLAG_FATAL | G_LOG_FLAG_RECURSION),
              [](const gchar* domain, GLogLevelFlags level, const gchar*, gpointer) {
                // GLib ends the process after this one, which must not look
                // like a crash without a reason.
                if (level & G_LOG_FLAG_FATAL) g_printerr("%s gave up\n", domain);
              },
              nullptr);
        }
        on_main([] {
          start = Start::kDone;
          for (FlMethodCall* call : early) {
            handle(call);
            g_object_unref(call);
          }
          early.clear();
        });
        return nullptr;
      },
      nullptr));
}

}  // namespace

// On any thread. Whoever asks for too much gets nothing, as if there were no
// memory left.
static GstMemory* picture_memory_alloc(GstAllocator*, gsize size, GstAllocationParams* params) {
  static GstAllocator* usual = gst_allocator_find(GST_ALLOCATOR_SYSMEM);
  if (size < kSmall) return gst_allocator_alloc(usual, size, params);
  struct Share {
    gsize size;
    std::shared_ptr<Appetite> film;
    ~Share() {
      memory_in_use -= size;
      if (film) film->memory -= size;
    }
  };
  std::unique_ptr<Share> share(new Share{size, current.film});
  Appetite* film = share->film.get();
  gsize together = memory_in_use += size;
  gsize of_film = film ? film->memory += size : 0;
  GstMemory* memory = nullptr;
  if (size <= (current.shows ? kLargestShown : kLargestDecoded) && together <= kMostTogether &&
      !(film && film->is_preview && of_film > kMostForOne))
    memory = gst_allocator_alloc(usual, size, params);
  if (!memory) {
    if (film) film->refuse();
    return nullptr;
  }
  // Told once the memory is free.
  gst_mini_object_weak_ref(
      GST_MINI_OBJECT(memory),
      [](gpointer share, GstMiniObject*) { delete static_cast<Share*>(share); }, share.release());
  return memory;
}

void player_plugin_register_with_registrar(FlPluginRegistrar* registrar) {
  textures = fl_plugin_registrar_get_texture_registrar(registrar);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel = fl_method_channel_new(fl_plugin_registrar_get_messenger(registrar), "app/player",
                                  FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, on_call, nullptr, nullptr);
}
