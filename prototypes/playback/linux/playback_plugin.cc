// SPDX-License-Identifier: AGPL-3.0-or-later
#include "include/playback_prototype/playback_plugin.h"

#include <gst/app/gstappsink.h>
#include <gst/app/gstappsrc.h>
#include <gst/gst.h>
#include <gst/video/video.h>

#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace {
struct Player;
}

// The picture that Flutter draws.
G_DECLARE_FINAL_TYPE(PlaybackTexture, playback_texture, PLAYBACK, TEXTURE, FlPixelBufferTexture)

struct _PlaybackTexture {
  FlPixelBufferTexture parent;
  std::mutex* lock;
  // The raster thread reads `shown` while the decoder fills `next`.
  std::vector<uint8_t>* next;
  std::vector<uint8_t>* shown;
  uint32_t width, height;
  bool fresh;
};

G_DEFINE_TYPE(PlaybackTexture, playback_texture, fl_pixel_buffer_texture_get_type())

static gboolean copy_pixels(FlPixelBufferTexture* base, const uint8_t** out, uint32_t* width,
                            uint32_t* height, GError**) {
  auto* self = PLAYBACK_TEXTURE(base);
  std::lock_guard<std::mutex> guard(*self->lock);
  if (self->fresh) std::swap(self->next, self->shown);
  self->fresh = false;
  static const uint8_t black[4] = {0, 0, 0, 255};
  bool empty = self->shown->empty();
  *out = empty ? black : self->shown->data();
  *width = empty ? 1 : self->width;
  *height = empty ? 1 : self->height;
  return TRUE;
}

static void playback_texture_finalize(GObject* object) {
  auto* self = PLAYBACK_TEXTURE(object);
  delete self->lock;
  delete self->next;
  delete self->shown;
  G_OBJECT_CLASS(playback_texture_parent_class)->finalize(object);
}

static void playback_texture_class_init(PlaybackTextureClass* type) {
  FL_PIXEL_BUFFER_TEXTURE_CLASS(type)->copy_pixels = copy_pixels;
  G_OBJECT_CLASS(type)->finalize = playback_texture_finalize;
}

static void playback_texture_init(PlaybackTexture* self) {
  self->lock = new std::mutex;
  self->next = new std::vector<uint8_t>;
  self->shown = new std::vector<uint8_t>;
}

namespace {

FlMethodChannel* channel;
FlTextureRegistrar* textures;

// Runs a function on the main thread, where Flutter's channels live.
template <typename F>
void on_main(F function) {
  g_idle_add(
      [](gpointer data) -> gboolean {
        std::unique_ptr<F> f(static_cast<F*>(data));
        (*f)();
        return G_SOURCE_REMOVE;
      },
      new F(std::move(function)));
}

int64_t number(FlValue* map, const char* key) {
  return fl_value_get_int(fl_value_lookup_string(map, key));
}

struct Player : std::enable_shared_from_this<Player> {
  int64_t id, length;
  GstElement* playbin = nullptr;
  PlaybackTexture* texture = nullptr;
  std::mutex lock;
  // The source is set by GStreamer's threads, `offset` is where it reads on,
  // and `turn` changes with every jump, so late answers are dropped. `piece`
  // is the part of the file read last: the MP4 parser asks for a few bytes at
  // a time and wants exactly as many as it asked for.
  GstElement* source = nullptr;
  guint64 offset = 0, piece_at = 0;
  guint wanted = 0;
  std::vector<uint8_t> piece;
  int turn = 0;
  bool asked = false;
  // GStreamer may read the file inside a seek or a change of state, and the
  // bytes come from the main thread. Every such call therefore runs on this
  // one thread, in order; on the main thread it would wait for itself.
  GThreadPool* worker = nullptr;
  double rate = 1;
  bool ready = false, closed = false;
  int frames = 0;
  guint watch = 0;

  struct Job {
    std::shared_ptr<Player> player;
    std::function<void()> task;
  };

  void work(std::function<void()> task) {
    auto* job = new Job{shared_from_this(), std::move(task)};
    g_thread_pool_push(worker, job, nullptr);
  }

  static void run_job(gpointer data, gpointer) {
    auto* job = static_cast<Job*>(data);
    job->task();
    // The last reference has to go on the main thread.
    on_main([job] { delete job; });
  }

  void send(const char* method, std::map<std::string, int64_t> values = {}) {
    if (closed) return;
    g_autoptr(FlValue) arguments = fl_value_new_map();
    fl_value_set_string_take(arguments, "id", fl_value_new_int(id));
    for (auto& [key, value] : values)
      fl_value_set_string_take(arguments, key.c_str(), fl_value_new_int(value));
    fl_method_channel_invoke_method(channel, method, arguments, nullptr, nullptr, nullptr);
  }

  // Called by GStreamer's threads.
  void need(guint size) {
    {
      std::lock_guard<std::mutex> guard(lock);
      wanted = size == G_MAXUINT || size == 0 ? 64 * 1024 : size;
    }
    feed();
  }

  // Hands out what was asked for, or asks Dart for it first.
  void feed() {
    GstElement* target;
    GstBuffer* buffer = nullptr;
    {
      std::lock_guard<std::mutex> guard(lock);
      if (!source || wanted == 0 || asked) return;
      guint64 end = MIN(offset + wanted, static_cast<guint64>(length));
      if (offset < end) {
        if (offset < piece_at || end > piece_at + piece.size()) {
          asked = true;
          guint64 from = offset;
          guint count = MIN(MAX(end - offset, 256 * 1024), length - offset);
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

  void jump(guint64 to) {
    std::lock_guard<std::mutex> guard(lock);
    offset = to;
    turn++;
    asked = false;
    wanted = 0;
  }

  void ask(guint64 from, guint count, int now) {
    struct Call {
      std::weak_ptr<Player> player;
      guint64 from;
      int turn;
    };
    g_autoptr(FlValue) arguments = fl_value_new_map();
    fl_value_set_string_take(arguments, "id", fl_value_new_int(id));
    fl_value_set_string_take(arguments, "offset", fl_value_new_int(from));
    fl_value_set_string_take(arguments, "length", fl_value_new_int(count));
    fl_method_channel_invoke_method(
        channel, "read", arguments, nullptr,
        [](GObject* object, GAsyncResult* result, gpointer data) {
          std::unique_ptr<Call> call(static_cast<Call*>(data));
          g_autoptr(FlMethodResponse) response =
              fl_method_channel_invoke_method_finish(FL_METHOD_CHANNEL(object), result, nullptr);
          FlValue* value =
              response ? fl_method_response_get_result(response, nullptr) : nullptr;
          if (auto self = call->player.lock()) self->answer(value, call->from, call->turn);
        },
        new Call{weak_from_this(), from, now});
  }

  void answer(FlValue* value, guint64 from, int asked_in) {
    bool good = value && fl_value_get_type(value) == FL_VALUE_TYPE_UINT8_LIST &&
                fl_value_get_length(value) > 0;
    {
      std::lock_guard<std::mutex> guard(lock);
      if (asked_in != turn || !source) return;
      asked = false;
      if (good) {
        const uint8_t* bytes = fl_value_get_uint8_list(value);
        piece.assign(bytes, bytes + fl_value_get_length(value));
        piece_at = from;
      }
      // A short answer means the file ends here.
      if (!good || from + piece.size() < MIN(offset + wanted, static_cast<guint64>(length)))
        length = from + (good ? piece.size() : 0);
    }
    feed();
  }

  GstFlowReturn picture(GstAppSink* sink) {
    g_autoptr(GstSample) sample = gst_app_sink_pull_sample(sink);
    return sample ? show(sample) : GST_FLOW_EOS;
  }

  GstFlowReturn show(GstSample* sample) {
    GstVideoInfo info;
    GstVideoFrame frame;
    if (!gst_video_info_from_caps(&info, gst_sample_get_caps(sample)) ||
        !gst_video_frame_map(&frame, &info, gst_sample_get_buffer(sample), GST_MAP_READ))
      return GST_FLOW_ERROR;
    {
      std::lock_guard<std::mutex> guard(*texture->lock);
      size_t row = 4 * info.width;
      texture->next->resize(row * info.height);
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
      if (++self->frames == 1 || self->frames % 30 == 0)
        self->send("frame", {{"count", self->frames}});
    });
    return GST_FLOW_OK;
  }

  void open(bool silent) {
    texture = PLAYBACK_TEXTURE(g_object_new(playback_texture_get_type(), nullptr));
    fl_texture_registrar_register_texture(textures, FL_TEXTURE(texture));
    playbin = gst_element_factory_make("playbin3", nullptr);
    worker = g_thread_pool_new(run_job, nullptr, 1, FALSE, nullptr);

    GstElement* video = gst_element_factory_make("appsink", nullptr);
    g_autoptr(GstCaps) caps = gst_caps_from_string("video/x-raw,format=RGBA");
    g_object_set(video, "caps", caps, "max-buffers", 2, nullptr);
    GstAppSinkCallbacks callbacks = {};
    callbacks.new_preroll = [](GstAppSink* sink, gpointer self) {
      g_autoptr(GstSample) sample = gst_app_sink_pull_preroll(sink);
      return sample ? static_cast<Player*>(self)->show(sample) : GST_FLOW_EOS;
    };
    callbacks.new_sample = [](GstAppSink* sink, gpointer self) {
      return static_cast<Player*>(self)->picture(sink);
    };
    gst_app_sink_set_callbacks(GST_APP_SINK(video), &callbacks, this, nullptr);

    // Keeps the pitch when the speed changes.
    GstElement* pitch = gst_element_factory_make("scaletempo", nullptr);
    g_object_set(playbin, "uri", "appsrc://", "video-sink", video, "audio-filter", pitch, nullptr);
    // Sound and pictures only: no subtitles, and never a file as a buffer.
    gst_util_set_object_arg(G_OBJECT(playbin), "flags", "video+audio+soft-volume");
    if (silent) {
      GstElement* none = gst_element_factory_make("fakesink", nullptr);
      g_object_set(none, "sync", TRUE, nullptr);
      g_object_set(playbin, "audio-sink", none, nullptr);
    }
    g_signal_connect(playbin, "source-setup",
                     G_CALLBACK(+[](GstElement*, GstElement* source, gpointer data) {
                       auto* self = static_cast<Player*>(data);
                       g_object_set(source, "size", self->length, "stream-type",
                                    GST_APP_STREAM_TYPE_RANDOM_ACCESS, "format", GST_FORMAT_BYTES,
                                    nullptr);
                       {
                         std::lock_guard<std::mutex> guard(self->lock);
                         self->source = GST_ELEMENT(gst_object_ref(source));
                       }
                       GstAppSrcCallbacks calls = {};
                       calls.need_data = [](GstAppSrc*, guint size, gpointer s) {
                         static_cast<Player*>(s)->need(size);
                       };
                       calls.seek_data = [](GstAppSrc*, guint64 to, gpointer s) -> gboolean {
                         static_cast<Player*>(s)->jump(to);
                         return TRUE;
                       };
                       gst_app_src_set_callbacks(GST_APP_SRC(source), &calls, self, nullptr);
                     }),
                     this);
    g_autoptr(GstBus) bus = gst_element_get_bus(playbin);
    watch = gst_bus_add_watch(
        bus,
        [](GstBus*, GstMessage* message, gpointer self) {
          return static_cast<Player*>(self)->message(message);
        },
        this);
    set_state(GST_STATE_PAUSED);
  }

  void set_state(GstState state) {
    work([this, state] {
      if (gst_element_set_state(playbin, state) == GST_STATE_CHANGE_FAILURE)
        on_main([self = shared_from_this()] { self->send("failed"); });
    });
  }

  gboolean message(GstMessage* message) {
    switch (GST_MESSAGE_TYPE(message)) {
      case GST_MESSAGE_ERROR:
        send("failed");
        break;
      case GST_MESSAGE_EOS:
        send("ended");
        break;
      case GST_MESSAGE_ASYNC_DONE:
        if (!ready) {
          ready = true;
          work([this] {
            gint64 duration = 0;
            gst_element_query_duration(playbin, GST_FORMAT_TIME, &duration);
            on_main([self = shared_from_this(), duration] {
              int64_t width, height;
              {
                std::lock_guard<std::mutex> guard(*self->texture->lock);
                width = self->texture->width;
                height = self->texture->height;
              }
              self->send("ready",
                         {{"ms", duration / GST_MSECOND}, {"width", width}, {"height", height}});
            });
            if (rate != 1) apply(-1);
          });
        }
        break;
      default:
        break;
    }
    return G_SOURCE_CONTINUE;
  }

  int64_t position() {
    gint64 now = 0;
    gst_element_query_position(playbin, GST_FORMAT_TIME, &now);
    return now / GST_MSECOND;
  }

  // GStreamer sets speed and position with the same call.
  void apply(int64_t milliseconds) {
    if (milliseconds < 0) milliseconds = position();
    gst_element_seek(playbin, rate, GST_FORMAT_TIME,
                     static_cast<GstSeekFlags>(GST_SEEK_FLAG_FLUSH | GST_SEEK_FLAG_ACCURATE),
                     GST_SEEK_TYPE_SET, milliseconds * GST_MSECOND, GST_SEEK_TYPE_NONE, 0);
  }

  // On the main thread. The pictures and callbacks stay valid until GStreamer
  // has stopped, because the job holds the player.
  void close() {
    if (watch) g_source_remove(watch);
    watch = 0;
    closed = true;
    {
      // Ends a read that nobody answers any more.
      std::lock_guard<std::mutex> guard(lock);
      if (source) gst_app_src_end_of_stream(GST_APP_SRC(source));
    }
    work([this] { gst_element_set_state(playbin, GST_STATE_NULL); });
  }

  ~Player() {
    gst_clear_object(&source);
    gst_clear_object(&playbin);
    g_thread_pool_free(worker, FALSE, FALSE);
    fl_texture_registrar_unregister_texture(textures, FL_TEXTURE(texture));
    g_clear_object(&texture);
  }
};

std::map<int64_t, std::shared_ptr<Player>> players;

void on_call(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const std::string method = fl_method_call_get_name(call);
  FlValue* arguments = fl_method_call_get_args(call);
  int64_t id = number(arguments, "id");
  g_autoptr(FlValue) result = nullptr;
  if (method == "open") {
    auto player = std::make_shared<Player>();
    player->id = id;
    player->length = number(arguments, "length");
    players[id] = player;
    player->open(fl_value_get_bool(fl_value_lookup_string(arguments, "silent")));
    result = fl_value_new_int(fl_texture_get_id(FL_TEXTURE(player->texture)));
  } else if (auto found = players.find(id); found != players.end()) {
    Player& player = *found->second;
    if (method == "play") {
      player.set_state(GST_STATE_PLAYING);
    } else if (method == "pause") {
      player.set_state(GST_STATE_PAUSED);
    } else if (method == "rate") {
      double rate = fl_value_get_float(fl_value_lookup_string(arguments, "rate"));
      bool ready = player.ready;
      player.work([&player, rate, ready] {
        player.rate = rate;
        if (ready) player.apply(-1);
      });
    } else if (method == "seek" || method == "position") {
      int64_t to = method == "seek" ? number(arguments, "ms") : -1;
      g_object_ref(call);
      player.work([&player, call, to] {
        if (to >= 0) player.apply(to);
        int64_t now = player.position();
        on_main([call, now] {
          g_autoptr(FlValue) result = fl_value_new_int(now);
          fl_method_call_respond_success(call, result, nullptr);
          g_object_unref(call);
        });
      });
      return;
    } else if (method == "close") {
      player.close();
      players.erase(found);
    }
  }
  fl_method_call_respond_success(call, result, nullptr);
}

}  // namespace

void playback_plugin_register_with_registrar(FlPluginRegistrar* registrar) {
  gst_init(nullptr, nullptr);
  textures = fl_plugin_registrar_get_texture_registrar(registrar);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel = fl_method_channel_new(fl_plugin_registrar_get_messenger(registrar),
                                  "playback_prototype", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, on_call, nullptr, nullptr);
}
