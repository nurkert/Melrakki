// SPDX-License-Identifier: AGPL-3.0-or-later
package app.player;

import android.content.Context;
import android.graphics.Bitmap;
import android.media.MediaDataSource;
import android.media.MediaMetadataRetriever;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import androidx.annotation.NonNull;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MediaItem;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.Player;
import androidx.media3.common.Tracks;
import androidx.media3.common.VideoSize;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.source.ProgressiveMediaSource;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.view.TextureRegistry;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.HashMap;
import java.util.Map;

/** Hands the calls of lib/src/player_channel.dart to ExoPlayer. All on the main thread. */
@UnstableApi
public final class PlayerPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
  private final Map<Integer, One> players = new HashMap<>();
  private MethodChannel channel;
  private TextureRegistry textures;
  private Context context;

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    context = binding.getApplicationContext();
    textures = binding.getTextureRegistry();
    channel = new MethodChannel(binding.getBinaryMessenger(), "app/player");
    channel.setMethodCallHandler(this);
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    closeAll();
    channel.setMethodCallHandler(null);
  }

  private void closeAll() {
    for (One player : players.values()) player.close();
    players.clear();
  }

  @Override
  public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
    if (call.method.equals("reset")) {
      closeAll();
      // ExoPlayer reads Ogg itself, and every Android has the decoder.
      result.success(true);
      return;
    }
    int id = call.<Integer>argument("id");
    if (call.method.equals("open")) {
      long length = call.<Number>argument("length").longValue();
      One player =
          new One(
              id,
              length,
              Boolean.TRUE.equals(call.argument("muted")),
              call.<Integer>argument("largestSide"),
              call.<Integer>argument("mostPixels"),
              call.<Integer>argument("longest"));
      players.put(id, player);
      result.success(player.surface.id());
      return;
    }
    One player = players.get(id);
    if (player == null) {
      result.success(null);
      return;
    }
    switch (call.method) {
      case "play" -> player.play();
      case "pause" -> player.pause();
      case "seek" -> player.player.seekTo(call.<Number>argument("ms").longValue());
      case "mute" -> player.setMuted(Boolean.TRUE.equals(call.argument("value")));
      // The pitch stays as it is.
      case "speed" -> player.player.setPlaybackParameters(
          new PlaybackParameters(call.<Double>argument("value").floatValue()));
      case "position" -> {
        result.success(player.player.getCurrentPosition());
        return;
      }
      case "picture" -> {
        player.firstPicture(result);
        return;
      }
      case "close" -> {
        player.close();
        players.remove(id);
      }
      default -> {
        result.notImplemented();
        return;
      }
    }
    result.success(null);
  }

  private final class One implements Player.Listener {
    final int id;
    final ByteReader bytes;
    final ExoPlayer player;
    final TextureRegistry.SurfaceProducer surface = textures.createSurfaceProducer();
    /** How large a picture may be. */
    private final int largestSide;
    private final int mostPixels;
    /** The longest side of a small picture. Null for the whole one. */
    private final Integer longest;
    private boolean isReady;
    private boolean isWanted;
    private boolean isClosed;

    One(
        int id, long length, boolean isMuted, int largestSide, int mostPixels, Integer longest) {
      this.id = id;
      this.largestSide = largestSide;
      this.mostPixels = mostPixels;
      this.longest = longest;
      bytes = new ByteReader(channel, id, length);
      player = new ExoPlayer.Builder(context).build();
      player.addListener(this);
      setMuted(isMuted);
      surface.setCallback(
          new TextureRegistry.SurfaceProducer.Callback() {
            @Override
            public void onSurfaceAvailable() {
              if (!isClosed) player.setVideoSurface(surface.getSurface());
            }

            @Override
            public void onSurfaceCleanup() {
              if (!isClosed) player.setVideoSurface(null);
            }
          });
      player.setVideoSurface(surface.getSurface());
      player.setMediaSource(
          new ProgressiveMediaSource.Factory(() -> new CallbackSource(bytes))
              .createMediaSource(MediaItem.fromUri("vault://media")));
      player.prepare();
    }

    /**
     * With sound, other programs become quiet, and it pauses for calls and when headphones are taken
     * off.
     */
    void setMuted(boolean isMuted) {
      AudioAttributes attributes =
          new AudioAttributes.Builder()
              .setUsage(C.USAGE_MEDIA)
              .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
              .build();
      player.setAudioAttributes(attributes, !isMuted);
      player.setHandleAudioBecomingNoisy(!isMuted);
      player.setVolume(isMuted ? 0 : 1);
    }

    void play() {
      isWanted = true;
      player.play();
    }

    void pause() {
      isWanted = false;
      player.pause();
    }

    void close() {
      isClosed = true;
      // First, because the player waits for its loading thread.
      bytes.close();
      player.release();
      surface.release();
    }

    private void send(String method, Map<String, Object> values) {
      if (isClosed) return;
      Map<String, Object> arguments = new HashMap<>(values);
      arguments.put("id", id);
      channel.invokeMethod(method, arguments);
    }

    @Override
    public void onPlaybackStateChanged(int state) {
      if (state == Player.STATE_ENDED) {
        // Otherwise a jump back would go on by itself.
        pause();
        send("ended", Map.of());
      }
      if (state != Player.STATE_READY || isReady) return;
      isReady = true;
      VideoSize size = player.getVideoSize();
      Format format = player.getVideoFormat();
      // The size is the turned one. Some surfaces turn the picture themselves.
      int turns =
          format == null || surface.handlesCropAndRotation() ? 0 : format.rotationDegrees / 90;
      long duration = player.getDuration();
      send(
          "ready",
          Map.of(
              "ms", duration == C.TIME_UNSET ? -1 : (int) duration,
              "width", size.width,
              "height", size.height,
              "turns", turns));
    }

    @Override
    public void onPlayWhenReadyChanged(boolean isPlaying, int reason) {
      if (isPlaying || !isWanted) return;
      isWanted = false;
      send("paused", Map.of());
    }

    @Override
    public void onTracksChanged(@NonNull Tracks tracks) {
      // Otherwise only the sound of it would play.
      if (tracks.containsType(C.TRACK_TYPE_VIDEO) && !tracks.isTypeSupported(C.TRACK_TYPE_VIDEO)) {
        send("failed", Map.of("reason", "unsupported"));
        return;
      }
      // Before the decoder starts.
      for (Tracks.Group group : tracks.getGroups()) {
        for (int i = 0; i < group.length; i++) {
          Format format = group.getTrackFormat(i);
          if (isTooLarge(format.width, format.height)) {
            tooLarge();
            return;
          }
        }
      }
    }

    private boolean isTooLarge(int width, int height) {
      return width > largestSide || height > largestSide || (long) width * height > mostPixels;
    }

    private void tooLarge() {
      // Dart closes it, but only a moment later.
      player.stop();
      send("failed", Map.of("reason", "unsupported"));
    }

    @Override
    public void onVideoSizeChanged(@NonNull VideoSize size) {
      // A file can say one size and hold another.
      if (isTooLarge(size.width, size.height)) {
        tooLarge();
        return;
      }
      if (size.width > 0) surface.setSize(size.width, size.height);
    }

    @Override
    public void onRenderedFirstFrame() {
      send("picture", Map.of());
    }

    @Override
    public void onPlayerError(@NonNull PlaybackException error) {
      // Only the kind: a text could say something about the file.
      String reason =
          switch (error.errorCode) {
            case PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED,
                PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES,
                PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
                PlaybackException.ERROR_CODE_DECODER_QUERY_FAILED -> "unsupported";
            case PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED -> "unrecognized";
            default -> "damaged";
          };
      send("failed", Map.of("reason", reason));
    }

    /** ExoPlayer gives no pixels, so the system's reader looks at the file once more. */
    void firstPicture(MethodChannel.Result result) {
      Handler main = new Handler(Looper.getMainLooper());
      new Thread(
              () -> {
                Map<String, Object> picture = null;
                MediaMetadataRetriever retriever = new MediaMetadataRetriever();
                try {
                  retriever.setDataSource(new RetrieverSource(bytes));
                  picture = pixels(frame(retriever));
                } catch (RuntimeException | OutOfMemoryError e) {
                  // No picture then.
                } finally {
                  try {
                    retriever.release();
                  } catch (IOException e) {
                    // It is gone.
                  }
                }
                Map<String, Object> found = picture;
                main.post(() -> result.success(found));
              },
              "player-picture")
          .start();
    }

    private Bitmap frame(MediaMetadataRetriever retriever) {
      int width = number(retriever, MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH);
      int height = number(retriever, MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT);
      // This reader finds the size by itself, so it is asked too.
      if (width <= 0 || height <= 0 || isTooLarge(width, height)) return null;
      if (longest == null || Math.max(width, height) <= longest || Build.VERSION.SDK_INT < 27) {
        return retriever.getFrameAtTime(0);
      }
      // Keeps the shape inside this square.
      return retriever.getScaledFrameAtTime(
          0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, longest, longest);
    }

    private int number(MediaMetadataRetriever retriever, int key) {
      String value = retriever.extractMetadata(key);
      return value == null ? 0 : Integer.parseInt(value);
    }

    private Map<String, Object> pixels(Bitmap frame) {
      if (frame == null) return null;
      Bitmap bitmap =
          frame.getConfig() == Bitmap.Config.ARGB_8888
              ? frame
              : frame.copy(Bitmap.Config.ARGB_8888, false);
      ByteBuffer buffer = ByteBuffer.allocate(bitmap.getByteCount());
      bitmap.copyPixelsToBuffer(buffer);
      return Map.of(
          "width", bitmap.getWidth(),
          "height", bitmap.getHeight(),
          "row", bitmap.getRowBytes(),
          "isBgra", false,
          "isTurned", true,
          "pixels", buffer.array());
    }
  }

  /** Never closes the bytes: the player may still read them. */
  private static final class RetrieverSource extends MediaDataSource {
    private final ByteReader bytes;

    RetrieverSource(ByteReader bytes) {
      this.bytes = bytes;
    }

    @Override
    public int readAt(long position, byte[] target, int offset, int size) throws IOException {
      if (size == 0) return 0;
      if (position >= bytes.length) return -1;
      int count = (int) Math.min(size, bytes.length - position);
      System.arraycopy(bytes.read(position, count), 0, target, offset, count);
      return count;
    }

    @Override
    public long getSize() {
      return bytes.length;
    }

    @Override
    public void close() {}
  }
}
