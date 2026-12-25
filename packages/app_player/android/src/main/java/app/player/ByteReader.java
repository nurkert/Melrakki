// SPDX-License-Identifier: AGPL-3.0-or-later
package app.player;

import android.os.Handler;
import android.os.Looper;
import androidx.annotation.NonNull;
import io.flutter.plugin.common.MethodChannel;
import java.io.IOException;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;

/** Asks Dart for the bytes of one file. Called on threads of the players, which may wait. */
final class ByteReader {
  final long length;
  private final MethodChannel channel;
  private final int id;
  private final Handler main = new Handler(Looper.getMainLooper());
  private final CompletableFuture<Void> closed = new CompletableFuture<>();

  ByteReader(MethodChannel channel, int id, long length) {
    this.channel = channel;
    this.id = id;
    this.length = length;
  }

  /** Ends every read that still waits. */
  void close() {
    closed.complete(null);
  }

  byte[] read(long start, int count) throws IOException {
    if (closed.isDone()) throw new IOException("closed");
    CompletableFuture<byte[]> answer = new CompletableFuture<>();
    Map<String, Object> arguments = Map.of("id", id, "start", start, "length", count);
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
      // Dart may load the file while it is asked, so there is no limit here.
      CompletableFuture.anyOf(answer, closed).get();
      byte[] bytes = answer.getNow(new byte[0]);
      if (bytes.length != count) throw new IOException("no bytes");
      return bytes;
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new IOException("stopped");
    } catch (ExecutionException e) {
      throw new IOException("no answer");
    }
  }
}
