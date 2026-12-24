// SPDX-License-Identifier: AGPL-3.0-or-later
package prototype.playback;

import android.content.Context;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import androidx.annotation.NonNull;
import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.Player;
import androidx.media3.common.VideoSize;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.BaseDataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.source.ProgressiveMediaSource;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.view.TextureRegistry;
import java.io.IOException;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

@UnstableApi
public final class PlaybackPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
  private final Map<Integer, One> players = new HashMap<>();
  private MethodChannel channel;
  private TextureRegistry textures;
  private Context context;

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    context = binding.getApplicationContext();
    textures = binding.getTextureRegistry();
    channel = new MethodChannel(binding.getBinaryMessenger(), "playback_prototype");
    channel.setMethodCallHandler(this);
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    for (One player : players.values()) player.close();
    players.clear();
    channel.setMethodCallHandler(null);
  }

  @Override
  public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
    int id = call.<Integer>argument("id");
    if (call.method.equals("open")) {
      One player = new One(id, call.<Number>argument("length").longValue());
      players.put(id, player);
      if (Boolean.TRUE.equals(call.argument("silent"))) player.player.setVolume(0);
      result.success(player.surface.id());
      return;
    }
    One player = players.get(id);
    Object answer = null;
    if (player != null) {
      switch (call.method) {
        case "play" -> player.player.play();
        case "pause" -> player.player.pause();
        case "seek" -> player.player.seekTo(call.<Number>argument("ms").longValue());
        // The pitch stays as it is.
        case "rate" -> player.player.setPlaybackParameters(
            new PlaybackParameters(call.<Double>argument("rate").floatValue()));
        case "position" -> answer = player.player.getCurrentPosition();
        case "close" -> {
          player.close();
          players.remove(id);
        }
        default -> {
          result.notImplemented();
          return;
        }
      }
    }
    result.success(answer);
  }

  private final class One implements Player.Listener {
    final int id;
    final ExoPlayer player;
    final TextureRegistry.SurfaceProducer surface = textures.createSurfaceProducer();
    boolean ready;

    One(int id, long length) {
      this.id = id;
      player = new ExoPlayer.Builder(context).build();
      player.addListener(this);
      player.setVideoSurface(surface.getSurface());
      player.setMediaSource(
          new ProgressiveMediaSource.Factory(() -> new Source(id, length))
              .createMediaSource(MediaItem.fromUri("vault://media")));
      player.prepare();
    }

    void close() {
      player.release();
      surface.release();
    }

    private void send(String method, Map<String, Object> values) {
      Map<String, Object> arguments = new HashMap<>(values);
      arguments.put("id", id);
      channel.invokeMethod(method, arguments);
    }

    @Override
    public void onPlaybackStateChanged(int state) {
      if (state == Player.STATE_ENDED) send("ended", Map.of());
      if (state != Player.STATE_READY || ready) return;
      ready = true;
      VideoSize size = player.getVideoSize();
      send(
          "ready",
          Map.of(
              "ms", Math.max(0, player.getDuration()), "width", size.width, "height", size.height));
    }

    @Override
    public void onVideoSizeChanged(@NonNull VideoSize size) {
      if (size.width > 0) surface.setSize(size.width, size.height);
    }

    @Override
    public void onRenderedFirstFrame() {
      send("frame", Map.of("count", 1));
    }

    @Override
    public void onPlayerError(@NonNull PlaybackException error) {
      send("failed", Map.of());
    }
  }

  /** Reads through Dart. ExoPlayer calls it on its own loading thread, which may wait. */
  private final class Source extends BaseDataSource {
    private static final int CHUNK = 256 * 1024;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final int id;
    private final long length;
    private long position;
    private long end;
    private byte[] buffer = new byte[0];
    private int used;
    private Uri uri;

    Source(int id, long length) {
      super(false);
      this.id = id;
      this.length = length;
    }

    @Override
    public long open(@NonNull DataSpec spec) throws IOException {
      transferInitializing(spec);
      uri = spec.uri;
      position = spec.position;
      if (position > length) throw new IOException("position");
      end = spec.length == C.LENGTH_UNSET ? length : Math.min(length, position + spec.length);
      buffer = new byte[0];
      used = 0;
      transferStarted(spec);
      return end - position;
    }

    @Override
    public int read(@NonNull byte[] target, int offset, int count) throws IOException {
      if (count == 0) return 0;
      if (used == buffer.length) {
        if (position >= end) return C.RESULT_END_OF_INPUT;
        buffer = ask((int) Math.min(CHUNK, end - position));
        used = 0;
        position += buffer.length;
      }
      int copied = Math.min(count, buffer.length - used);
      System.arraycopy(buffer, used, target, offset, copied);
      used += copied;
      bytesTransferred(copied);
      return copied;
    }

    private byte[] ask(int count) throws IOException {
      CompletableFuture<byte[]> answer = new CompletableFuture<>();
      Map<String, Object> arguments = Map.of("id", id, "offset", position, "length", count);
      main.post(
          () ->
              channel.invokeMethod(
                  "read",
                  arguments,
                  new MethodChannel.Result() {
                    @Override
                    public void success(Object bytes) {
                      answer.complete(bytes instanceof byte[] ? (byte[]) bytes : new byte[0]);
                    }

                    @Override
                    public void error(@NonNull String code, String message, Object details) {
                      answer.complete(new byte[0]);
                    }

                    @Override
                    public void notImplemented() {
                      answer.complete(new byte[0]);
                    }
                  }));
      try {
        byte[] bytes = answer.get(10, TimeUnit.SECONDS);
        if (bytes.length == 0) throw new IOException("no data");
        return bytes;
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        throw new IOException("stopped");
      } catch (ExecutionException | TimeoutException e) {
        throw new IOException("no answer");
      }
    }

    @Override
    public Uri getUri() {
      return uri;
    }

    @Override
    public void close() {
      if (uri == null) return;
      uri = null;
      transferEnded();
    }
  }
}
