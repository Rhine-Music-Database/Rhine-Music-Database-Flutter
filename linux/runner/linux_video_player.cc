#include "linux_video_player.h"

#include <gio/gio.h>
#include <gst/app/gstappsink.h>
#include <gst/gst.h>
#include <gst/video/video.h>

#include <algorithm>
#include <cmath>
#include <cstring>

struct RhineVideoTexture;
struct RhineVideoTextureClass;

struct RhineVideoTexture {
  FlPixelBufferTexture parent_instance;
  GMutex mutex;
  GByteArray* pending;
  GByteArray* displayed;
  guint pending_width;
  guint pending_height;
  guint displayed_width;
  guint displayed_height;
  FlTextureRegistrar* registrar;
};

struct RhineVideoTextureClass {
  FlPixelBufferTextureClass parent_class;
};

G_DEFINE_TYPE(RhineVideoTexture, rhine_video_texture,
              fl_pixel_buffer_texture_get_type())

static gboolean rhine_video_texture_copy_pixels(FlPixelBufferTexture* texture,
                                                const uint8_t** buffer,
                                                uint32_t* width,
                                                uint32_t* height,
                                                GError** error) {
  RhineVideoTexture* self = reinterpret_cast<RhineVideoTexture*>(texture);
  g_mutex_lock(&self->mutex);
  if (self->pending != nullptr) {
    if (self->displayed != nullptr) {
      g_byte_array_unref(self->displayed);
    }
    self->displayed = self->pending;
    self->displayed_width = self->pending_width;
    self->displayed_height = self->pending_height;
    self->pending = nullptr;
  }
  if (self->displayed == nullptr || self->displayed->len == 0 ||
      self->displayed_width == 0 || self->displayed_height == 0) {
    g_mutex_unlock(&self->mutex);
    if (error != nullptr) {
      g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_NOT_FOUND,
                          "Linux video frame is not ready");
    }
    return FALSE;
  }
  *buffer = self->displayed->data;
  *width = self->displayed_width;
  *height = self->displayed_height;
  g_mutex_unlock(&self->mutex);
  return TRUE;
}

static void rhine_video_texture_finalize(GObject* object) {
  RhineVideoTexture* self = reinterpret_cast<RhineVideoTexture*>(object);
  g_clear_pointer(&self->pending, g_byte_array_unref);
  g_clear_pointer(&self->displayed, g_byte_array_unref);
  g_mutex_clear(&self->mutex);
  G_OBJECT_CLASS(rhine_video_texture_parent_class)->finalize(object);
}

static void rhine_video_texture_class_init(RhineVideoTextureClass* klass) {
  G_OBJECT_CLASS(klass)->finalize = rhine_video_texture_finalize;
  FL_PIXEL_BUFFER_TEXTURE_CLASS(klass)->copy_pixels =
      rhine_video_texture_copy_pixels;
}

static void rhine_video_texture_init(RhineVideoTexture* self) {
  g_mutex_init(&self->mutex);
  self->pending = nullptr;
  self->displayed = nullptr;
  self->pending_width = 0;
  self->pending_height = 0;
  self->displayed_width = 0;
  self->displayed_height = 0;
  self->registrar = nullptr;
}

static void rhine_video_texture_push(RhineVideoTexture* self,
                                     const guint8* data, guint stride,
                                     guint width, guint height) {
  if (data == nullptr || width == 0 || height == 0 || width > 8192 ||
      height > 8192) {
    return;
  }
  const gsize row_bytes = static_cast<gsize>(width) * 4;
  const gsize total_bytes = row_bytes * height;
  if (total_bytes > G_MAXUINT) {
    return;
  }
  GByteArray* frame = g_byte_array_sized_new(static_cast<guint>(total_bytes));
  g_byte_array_set_size(frame, static_cast<guint>(total_bytes));
  for (guint y = 0; y < height; ++y) {
    const guint8* source = data + static_cast<gsize>(y) * stride;
    guint8* target = frame->data + static_cast<gsize>(y) * row_bytes;
    std::memcpy(target, source, row_bytes);
    for (guint x = 0; x < width; ++x) {
      target[x * 4 + 3] = 0xFF;
    }
  }
  g_mutex_lock(&self->mutex);
  g_clear_pointer(&self->pending, g_byte_array_unref);
  self->pending = frame;
  self->pending_width = width;
  self->pending_height = height;
  g_mutex_unlock(&self->mutex);
  if (self->registrar != nullptr) {
    fl_texture_registrar_mark_texture_frame_available(self->registrar,
                                                      FL_TEXTURE(self));
  }
}

struct _LinuxVideoHost {
  FlBinaryMessenger* messenger;
  FlTextureRegistrar* registrar;
  FlMethodCodec* codec;
  FlMethodChannel* method_channel;
  GHashTable* players;
};

typedef struct _LinuxVideoPlayer LinuxVideoPlayer;

struct _LinuxVideoPlayer {
  LinuxVideoHost* host;
  gint64 id;
  RhineVideoTexture* texture;
  gboolean texture_registered;
  GstElement* pipeline;
  GstElement* appsink;
  FlEventChannel* events;
  guint bus_watch_id;
  gboolean listening;
  gboolean initialized;
  gboolean looping;
  gdouble rate;
  gchar* pending_error_code;
  gchar* pending_error_message;
};

static void respond_error(FlMethodCall* method_call, const gchar* code,
                          const gchar* message) {
  g_autoptr(FlMethodResponse) response =
      FL_METHOD_RESPONSE(fl_method_error_response_new(code, message, nullptr));
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Linux video channel failed to respond: %s",
              error != nullptr ? error->message : code);
  }
}

static void respond_value(FlMethodCall* method_call, FlValue* value) {
  g_autoptr(FlMethodResponse) response =
      FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Linux video channel failed to respond: %s",
              error != nullptr ? error->message : "unknown");
  }
}

static void respond_null(FlMethodCall* method_call) {
  respond_value(method_call, nullptr);
}

static void respond_int(FlMethodCall* method_call, gint64 value) {
  g_autoptr(FlValue) result = fl_value_new_int(value);
  respond_value(method_call, result);
}

static FlValue* arg_value(FlValue* args, const gchar* name) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  return fl_value_lookup_string(args, name);
}

static gboolean arg_int(FlValue* args, const gchar* name, gint64* value) {
  FlValue* item = arg_value(args, name);
  if (item == nullptr || fl_value_get_type(item) != FL_VALUE_TYPE_INT) {
    return FALSE;
  }
  *value = fl_value_get_int(item);
  return TRUE;
}

static gboolean arg_bool(FlValue* args, const gchar* name, gboolean* value) {
  FlValue* item = arg_value(args, name);
  if (item == nullptr || fl_value_get_type(item) != FL_VALUE_TYPE_BOOL) {
    return FALSE;
  }
  *value = fl_value_get_bool(item);
  return TRUE;
}

static gboolean arg_double(FlValue* args, const gchar* name, double* value) {
  FlValue* item = arg_value(args, name);
  if (item == nullptr || fl_value_get_type(item) != FL_VALUE_TYPE_FLOAT) {
    return FALSE;
  }
  *value = fl_value_get_float(item);
  return TRUE;
}

static LinuxVideoPlayer* find_player(LinuxVideoHost* host, gint64 id) {
  if (host == nullptr || host->players == nullptr) {
    return nullptr;
  }
  return static_cast<LinuxVideoPlayer*>(
      g_hash_table_lookup(host->players, &id));
}

static void send_event(LinuxVideoPlayer* player, FlValue* event) {
  if (player == nullptr || player->events == nullptr || !player->listening) {
    return;
  }
  g_autoptr(GError) error = nullptr;
  if (!fl_event_channel_send(player->events, event, nullptr, &error)) {
    g_warning("Linux video event send failed: %s",
              error != nullptr ? error->message : "unknown");
  }
}

static void send_state_event(LinuxVideoPlayer* player, gboolean playing) {
  g_autoptr(FlValue) event = fl_value_new_map();
  fl_value_set_string_take(event, "type",
                           fl_value_new_string("isPlayingStateUpdate"));
  fl_value_set_string_take(event, "isPlaying", fl_value_new_bool(playing));
  send_event(player, event);
}

static void send_error_event(LinuxVideoPlayer* player, const gchar* code,
                             const gchar* message) {
  if (player == nullptr) {
    return;
  }
  if (!player->listening && player->events != nullptr) {
    g_free(player->pending_error_code);
    g_free(player->pending_error_message);
    player->pending_error_code = g_strdup(code);
    player->pending_error_message = g_strdup(message);
    return;
  }
  if (player->events == nullptr) {
    return;
  }
  g_autoptr(GError) error = nullptr;
  if (!fl_event_channel_send_error(player->events, code, message, nullptr,
                                   nullptr, &error)) {
    g_warning("Linux video error send failed: %s",
              error != nullptr ? error->message : code);
  }
}

static GstFlowReturn video_new_sample_cb(GstAppSink* sink, gpointer user_data) {
  LinuxVideoPlayer* player = static_cast<LinuxVideoPlayer*>(user_data);
  GstSample* sample = gst_app_sink_pull_sample(sink);
  if (sample == nullptr) {
    return GST_FLOW_OK;
  }
  GstBuffer* buffer = gst_sample_get_buffer(sample);
  GstCaps* caps = gst_sample_get_caps(sample);
  GstVideoInfo info = {};
  if (buffer != nullptr && caps != nullptr &&
      gst_video_info_from_caps(&info, caps) &&
      GST_VIDEO_INFO_FORMAT(&info) == GST_VIDEO_FORMAT_RGBA) {
    GstVideoFrame frame;
    if (gst_video_frame_map(&frame, &info, buffer, GST_MAP_READ)) {
      rhine_video_texture_push(
          player->texture,
          static_cast<const guint8*>(GST_VIDEO_FRAME_PLANE_DATA(&frame, 0)),
          GST_VIDEO_FRAME_PLANE_STRIDE(&frame, 0), GST_VIDEO_INFO_WIDTH(&info),
          GST_VIDEO_INFO_HEIGHT(&info));
      gst_video_frame_unmap(&frame);
    }
  }
  gst_sample_unref(sample);
  return GST_FLOW_OK;
}

static void emit_initialized(LinuxVideoPlayer* player) {
  if (player == nullptr || player->initialized || player->pipeline == nullptr) {
    return;
  }
  gint64 duration = 0;
  if (!gst_element_query_duration(player->pipeline, GST_FORMAT_TIME,
                                  &duration) ||
      duration < 0) {
    duration = 0;
  }
  guint width = 0;
  guint height = 0;
  if (player->appsink != nullptr) {
    GstPad* pad = gst_element_get_static_pad(player->appsink, "sink");
    if (pad != nullptr) {
      GstCaps* caps = gst_pad_get_current_caps(pad);
      if (caps != nullptr) {
        GstVideoInfo info;
        if (gst_video_info_from_caps(&info, caps)) {
          width = GST_VIDEO_INFO_WIDTH(&info);
          height = GST_VIDEO_INFO_HEIGHT(&info);
        }
        gst_caps_unref(caps);
      }
      gst_object_unref(pad);
    }
  }
  if (width == 0 || height == 0) {
    width = 1280;
    height = 720;
  }
  player->initialized = TRUE;
  g_autoptr(FlValue) event = fl_value_new_map();
  fl_value_set_string_take(event, "type", fl_value_new_string("initialized"));
  fl_value_set_string_take(event, "durationMs",
                           fl_value_new_int(duration / GST_MSECOND));
  fl_value_set_string_take(event, "width",
                           fl_value_new_int(static_cast<gint64>(width)));
  fl_value_set_string_take(event, "height",
                           fl_value_new_int(static_cast<gint64>(height)));
  fl_value_set_string_take(event, "rotationCorrection", fl_value_new_int(0));
  send_event(player, event);
}

static gboolean video_bus_cb(GstBus* bus, GstMessage* message,
                             gpointer user_data) {
  (void)bus;
  LinuxVideoPlayer* player = static_cast<LinuxVideoPlayer*>(user_data);
  switch (GST_MESSAGE_TYPE(message)) {
    case GST_MESSAGE_ASYNC_DONE:
      if (player->pipeline != nullptr &&
          GST_MESSAGE_SRC(message) == GST_OBJECT(player->pipeline) &&
          GST_STATE(player->pipeline) >= GST_STATE_PAUSED) {
        emit_initialized(player);
      }
      break;
    case GST_MESSAGE_EOS:
      if (player->looping && player->pipeline != nullptr) {
        gst_element_seek_simple(player->pipeline, GST_FORMAT_TIME,
                                GST_SEEK_FLAG_FLUSH, 0);
        gst_element_set_state(player->pipeline, GST_STATE_PLAYING);
      } else {
        g_autoptr(FlValue) event = fl_value_new_map();
        fl_value_set_string_take(event, "type",
                                 fl_value_new_string("completed"));
        send_event(player, event);
      }
      break;
    case GST_MESSAGE_BUFFERING: {
      gint percent = 0;
      gst_message_parse_buffering(message, &percent);
      g_autoptr(FlValue) event = fl_value_new_map();
      fl_value_set_string_take(
          event, "type",
          fl_value_new_string(percent < 100 ? "bufferingStart"
                                            : "bufferingEnd"));
      send_event(player, event);
      break;
    }
    case GST_MESSAGE_ERROR: {
      g_autoptr(GError) error = nullptr;
      g_autofree gchar* debug = nullptr;
      gst_message_parse_error(message, &error, &debug);
      send_error_event(
          player, "gstreamer-error",
          error != nullptr ? error->message : "GStreamer playback failed");
      break;
    }
    default:
      break;
  }
  return G_SOURCE_CONTINUE;
}

static void video_player_free(gpointer data) {
  LinuxVideoPlayer* player = static_cast<LinuxVideoPlayer*>(data);
  if (player == nullptr) {
    return;
  }
  if (player->bus_watch_id != 0) {
    g_source_remove(player->bus_watch_id);
    player->bus_watch_id = 0;
  }
  if (player->pipeline != nullptr) {
    gst_element_set_state(player->pipeline, GST_STATE_NULL);
    gst_element_get_state(player->pipeline, nullptr, nullptr, GST_SECOND);
  }
  if (player->texture != nullptr && player->texture_registered &&
      player->host != nullptr && player->host->registrar != nullptr) {
    fl_texture_registrar_unregister_texture(player->host->registrar,
                                            FL_TEXTURE(player->texture));
  }
  g_clear_object(&player->events);
  if (player->appsink != nullptr) {
    gst_object_unref(player->appsink);
  }
  if (player->pipeline != nullptr) {
    gst_object_unref(player->pipeline);
  }
  if (player->texture != nullptr) {
    g_object_unref(player->texture);
  }
  g_free(player->pending_error_code);
  g_free(player->pending_error_message);
  g_free(player);
}

static FlMethodErrorResponse* video_event_listen_cb(FlEventChannel* channel,
                                                    FlValue* args,
                                                    gpointer user_data) {
  (void)channel;
  (void)args;
  LinuxVideoPlayer* player = static_cast<LinuxVideoPlayer*>(user_data);
  player->listening = TRUE;
  if (player->pending_error_code != nullptr &&
      player->pending_error_message != nullptr) {
    g_autoptr(GError) error = nullptr;
    fl_event_channel_send_error(player->events, player->pending_error_code,
                                player->pending_error_message, nullptr, nullptr,
                                &error);
    g_clear_pointer(&player->pending_error_code, g_free);
    g_clear_pointer(&player->pending_error_message, g_free);
    return nullptr;
  }
  if (player->pipeline != nullptr && !player->initialized) {
    gst_element_set_state(player->pipeline, GST_STATE_PAUSED);
  }
  return nullptr;
}

static FlMethodErrorResponse* video_event_cancel_cb(FlEventChannel* channel,
                                                    FlValue* args,
                                                    gpointer user_data) {
  (void)channel;
  (void)args;
  LinuxVideoPlayer* player = static_cast<LinuxVideoPlayer*>(user_data);
  player->listening = FALSE;
  return nullptr;
}

static gboolean create_player(LinuxVideoHost* host, const gchar* uri,
                              LinuxVideoPlayer** created,
                              gchar** error_message) {
  LinuxVideoPlayer* player = g_new0(LinuxVideoPlayer, 1);
  player->host = host;
  player->rate = 1.0;

  player->pipeline = gst_element_factory_make("playbin", nullptr);
  GstElement* appsink = gst_element_factory_make("appsink", nullptr);
  GstElement* convert = gst_element_factory_make("videoconvert", nullptr);
  GstElement* video_bin = gst_bin_new("rhine-video-sink");
  GstElement* audio_sink = gst_element_factory_make("fakesink", nullptr);
  if (player->pipeline == nullptr || appsink == nullptr || convert == nullptr ||
      video_bin == nullptr || audio_sink == nullptr) {
    *error_message =
        g_strdup("GStreamer 缺少 playbin/appsink/videoconvert/fakesink 插件");
    if (player->pipeline != nullptr) {
      gst_object_unref(player->pipeline);
    }
    if (appsink != nullptr) {
      gst_object_unref(appsink);
    }
    if (convert != nullptr) {
      gst_object_unref(convert);
    }
    if (video_bin != nullptr) {
      gst_object_unref(video_bin);
    }
    if (audio_sink != nullptr) {
      gst_object_unref(audio_sink);
    }
    g_free(player);
    return FALSE;
  }

  GstCaps* caps = gst_caps_from_string("video/x-raw,format=RGBA");
  gst_app_sink_set_caps(GST_APP_SINK(appsink), caps);
  gst_caps_unref(caps);
  gst_app_sink_set_max_buffers(GST_APP_SINK(appsink), 2);
  gst_app_sink_set_drop(GST_APP_SINK(appsink), TRUE);
  gst_app_sink_set_emit_signals(GST_APP_SINK(appsink), TRUE);
  gst_bin_add_many(GST_BIN(video_bin), convert, appsink, nullptr);
  if (!gst_element_link(convert, appsink)) {
    *error_message = g_strdup("GStreamer 无法连接视频转换器");
    gst_object_unref(player->pipeline);
    gst_object_unref(video_bin);
    gst_object_unref(audio_sink);
    g_free(player);
    return FALSE;
  }
  GstPad* sink_pad = gst_element_get_static_pad(convert, "sink");
  gst_element_add_pad(video_bin, gst_ghost_pad_new("sink", sink_pad));
  gst_object_unref(sink_pad);

  g_object_set(player->pipeline, "video-sink", video_bin, "audio-sink",
               audio_sink, "uri", uri, nullptr);
  gst_object_unref(audio_sink);
  player->appsink = GST_ELEMENT(gst_object_ref(appsink));
  gst_object_unref(video_bin);
  g_signal_connect(appsink, "new-sample", G_CALLBACK(video_new_sample_cb),
                   player);

  player->texture = reinterpret_cast<RhineVideoTexture*>(
      g_object_new(rhine_video_texture_get_type(), nullptr));
  player->texture->registrar = host->registrar;
  if (!fl_texture_registrar_register_texture(host->registrar,
                                             FL_TEXTURE(player->texture))) {
    *error_message = g_strdup("无法注册 Linux 视频纹理");
    video_player_free(player);
    return FALSE;
  }
  player->texture_registered = TRUE;
  player->id = fl_texture_get_id(FL_TEXTURE(player->texture));
  if (player->id <= 0) {
    *error_message = g_strdup("Linux 视频纹理编号无效");
    video_player_free(player);
    return FALSE;
  }

  g_autofree gchar* channel_name = g_strdup_printf(
      "rhine.music/linux_video/%" G_GINT64_FORMAT "/events", player->id);
  player->events =
      fl_event_channel_new(host->messenger, channel_name, host->codec);
  fl_event_channel_set_stream_handlers(player->events, video_event_listen_cb,
                                       video_event_cancel_cb, player, nullptr);

  GstBus* bus = gst_element_get_bus(player->pipeline);
  player->bus_watch_id = gst_bus_add_watch(bus, video_bus_cb, player);
  gst_object_unref(bus);

  if (gst_element_set_state(player->pipeline, GST_STATE_READY) ==
      GST_STATE_CHANGE_FAILURE) {
    *error_message = g_strdup("GStreamer 无法加载视频");
    video_player_free(player);
    return FALSE;
  }
  *created = player;
  return TRUE;
}

static void video_method_call_cb(FlMethodChannel* channel,
                                 FlMethodCall* method_call,
                                 gpointer user_data) {
  (void)channel;
  LinuxVideoHost* host = static_cast<LinuxVideoHost*>(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  if (g_strcmp0(method, "init") == 0) {
    g_hash_table_remove_all(host->players);
    respond_null(method_call);
    return;
  }
  if (g_strcmp0(method, "create") == 0) {
    FlValue* uri_value = arg_value(args, "uri");
    if (uri_value == nullptr ||
        fl_value_get_type(uri_value) != FL_VALUE_TYPE_STRING) {
      respond_error(method_call, "invalid-args", "Missing video URI");
      return;
    }
    const gchar* uri = fl_value_get_string(uri_value);
    if (!gst_uri_is_valid(uri)) {
      respond_error(method_call, "invalid-uri", "Invalid video URI");
      return;
    }
    LinuxVideoPlayer* player = nullptr;
    g_autofree gchar* error_message = nullptr;
    if (!create_player(host, uri, &player, &error_message)) {
      respond_error(method_call, "create-failed",
                    error_message != nullptr ? error_message
                                             : "Could not create video player");
      return;
    }
    gint64* key = g_new(gint64, 1);
    *key = player->id;
    g_hash_table_insert(host->players, key, player);
    respond_int(method_call, player->id);
    return;
  }

  gint64 player_id = 0;
  if (!arg_int(args, "playerId", &player_id)) {
    respond_error(method_call, "invalid-args", "Missing playerId");
    return;
  }
  LinuxVideoPlayer* player = find_player(host, player_id);
  if (player == nullptr) {
    respond_error(method_call, "unknown-player", "Video player is unavailable");
    return;
  }
  if (g_strcmp0(method, "dispose") == 0) {
    g_hash_table_remove(host->players, &player_id);
    respond_null(method_call);
    return;
  }
  if (g_strcmp0(method, "play") == 0) {
    gst_element_set_state(player->pipeline, GST_STATE_PLAYING);
    send_state_event(player, TRUE);
    respond_null(method_call);
    return;
  }
  if (g_strcmp0(method, "pause") == 0) {
    gst_element_set_state(player->pipeline, GST_STATE_PAUSED);
    send_state_event(player, FALSE);
    respond_null(method_call);
    return;
  }
  if (g_strcmp0(method, "setLooping") == 0) {
    gboolean looping = FALSE;
    if (!arg_bool(args, "looping", &looping)) {
      respond_error(method_call, "invalid-args", "Missing looping flag");
      return;
    }
    player->looping = looping;
    respond_null(method_call);
    return;
  }
  if (g_strcmp0(method, "seekTo") == 0) {
    gint64 position_ms = 0;
    if (!arg_int(args, "positionMs", &position_ms)) {
      respond_error(method_call, "invalid-args", "Missing seek position");
      return;
    }
    position_ms = std::max<gint64>(0, position_ms);
    const GstSeekFlags flags =
        static_cast<GstSeekFlags>(GST_SEEK_FLAG_FLUSH | GST_SEEK_FLAG_ACCURATE);
    gst_element_seek(player->pipeline, player->rate, GST_FORMAT_TIME, flags,
                     GST_SEEK_TYPE_SET, position_ms * GST_MSECOND,
                     GST_SEEK_TYPE_NONE, 0);
    respond_null(method_call);
    return;
  }
  if (g_strcmp0(method, "setPlaybackSpeed") == 0) {
    double speed = 1.0;
    if (!arg_double(args, "speed", &speed) || !(speed > 0.0) ||
        !std::isfinite(speed)) {
      respond_error(method_call, "invalid-args", "Invalid playback speed");
      return;
    }
    if (std::abs(speed - player->rate) < 1e-9) {
      respond_null(method_call);
      return;
    }
    player->rate = speed;
    if (player->initialized) {
      gint64 position = 0;
      if (gst_element_query_position(player->pipeline, GST_FORMAT_TIME,
                                     &position) &&
          position >= 0) {
        const GstSeekFlags flags = static_cast<GstSeekFlags>(
            GST_SEEK_FLAG_FLUSH | GST_SEEK_FLAG_ACCURATE);
        gst_element_seek(player->pipeline, speed, GST_FORMAT_TIME, flags,
                         GST_SEEK_TYPE_SET, position, GST_SEEK_TYPE_NONE, 0);
      }
    }
    respond_null(method_call);
    return;
  }
  if (g_strcmp0(method, "getPosition") == 0) {
    gint64 position = 0;
    if (!gst_element_query_position(player->pipeline, GST_FORMAT_TIME,
                                    &position) ||
        position < 0) {
      position = 0;
    }
    respond_int(method_call, position / GST_MSECOND);
    return;
  }
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond_not_implemented(method_call, &error)) {
    g_warning("Linux video channel failed to reject method: %s",
              error != nullptr ? error->message : method);
  }
}

LinuxVideoHost* linux_video_host_new(FlBinaryMessenger* messenger,
                                     FlTextureRegistrar* registrar) {
  gst_init(nullptr, nullptr);
  LinuxVideoHost* host = g_new0(LinuxVideoHost, 1);
  host->messenger = messenger;
  host->registrar = registrar != nullptr
                        ? FL_TEXTURE_REGISTRAR(g_object_ref(registrar))
                        : nullptr;
  host->codec = FL_METHOD_CODEC(fl_standard_method_codec_new());
  host->players = g_hash_table_new_full(g_int64_hash, g_int64_equal, g_free,
                                        video_player_free);
  host->method_channel =
      fl_method_channel_new(messenger, "rhine.music/linux_video", host->codec);
  fl_method_channel_set_method_call_handler(
      host->method_channel, video_method_call_cb, host, nullptr);
  return host;
}

void linux_video_host_free(LinuxVideoHost* host) {
  if (host == nullptr) {
    return;
  }
  g_clear_object(&host->method_channel);
  g_clear_pointer(&host->players, g_hash_table_unref);
  g_clear_object(&host->codec);
  g_clear_object(&host->registrar);
  g_free(host);
}
