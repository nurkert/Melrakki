// SPDX-License-Identifier: AGPL-3.0-or-later
package app.player;

import android.net.Uri;
import androidx.annotation.NonNull;
import androidx.media3.common.C;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.BaseDataSource;
import androidx.media3.datasource.DataSpec;
import java.io.IOException;

/** What ExoPlayer reads from, on its own loading thread. */
@UnstableApi
final class CallbackSource extends BaseDataSource {
  private static final int PIECE = 256 * 1024;
  private final ByteReader bytes;
  private long position;
  private long end;
  private byte[] buffer = new byte[0];
  private int used;
  private Uri uri;

  CallbackSource(ByteReader bytes) {
    super(false);
    this.bytes = bytes;
  }

  @Override
  public long open(@NonNull DataSpec spec) throws IOException {
    transferInitializing(spec);
    position = spec.position;
    if (position > bytes.length) throw new IOException("position");
    uri = spec.uri;
    end =
        spec.length == C.LENGTH_UNSET
            ? bytes.length
            : Math.min(bytes.length, position + spec.length);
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
      buffer = bytes.read(position, (int) Math.min(PIECE, end - position));
      used = 0;
      position += buffer.length;
    }
    int copied = Math.min(count, buffer.length - used);
    System.arraycopy(buffer, used, target, offset, copied);
    used += copied;
    bytesTransferred(copied);
    return copied;
  }

  @Override
  public Uri getUri() {
    return uri;
  }

  @Override
  public void close() {
    buffer = new byte[0];
    used = 0;
    if (uri == null) return;
    uri = null;
    transferEnded();
  }
}
