package dev.magictiles.android.sources;

/** A display receipt, not a transfer result. Scoped to one file in one batch attempt. */
final class TelegramFileProgress {
    final long attempt;
    final long message;
    final int file;
    final Float value;

    private TelegramFileProgress(long attempt, long message, int file, Float value) {
        this.attempt = attempt;
        this.message = message;
        this.file = file;
        this.value = value;
    }

    static TelegramFileProgress receive(TelegramFileProgress previous, long attempt, long message,
                                        int file, Float reported) {
        final boolean same = previous != null && previous.attempt == attempt
                && previous.message == message && previous.file == file;
        final Float finite = reported == null || !Float.isFinite(reported)
                ? null : Math.max(0f, Math.min(1f, reported));
        // A null during the library write, or a stale smaller estimate, does not rewind this file.
        if (same && (finite == null || (previous.value != null && finite <= previous.value))) {
            return previous;
        }
        return new TelegramFileProgress(attempt, message, file, finite);
    }

    static float albumFraction(int saved, int expected, Float inFlight) {
        if (expected < 1) return 0f;
        if (saved >= expected) return 1f;
        final float sample = inFlight == null || !Float.isFinite(inFlight) ? 0f
                : Math.max(0f, Math.min(1f, inFlight));
        return Math.max(0f, Math.min(Math.nextDown(1f), (saved + sample) / expected));
    }
}
