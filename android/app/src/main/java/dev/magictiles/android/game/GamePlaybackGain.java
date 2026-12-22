package dev.magictiles.android.game;

/** A single player's gain subscription. Source callbacks may arrive on any thread. */
public final class GamePlaybackGain implements AutoCloseable {
    public interface Source {
        float read();
        Runnable watch(Runnable onChanged);
    }
    public interface Owner {
        boolean isCurrent();
        void post(Runnable action);
    }
    public interface Sink {
        void gain(float value);
    }

    public static float normalize(float value) {
        return Float.isFinite(value) ? Math.min(1f, Math.max(0f, value)) : 1f;
    }

    private final Source source;
    private final Owner owner;
    private final Sink sink;
    // Accessed only on the same thread that owns the player.
    private float applied;
    private boolean closed;
    private Runnable unwatch;

    public static GamePlaybackGain attach(Source source, Owner owner, Sink sink, float initialGain) {
        if (!owner.isCurrent()) throw new IllegalStateException("Attach on the player thread");
        GamePlaybackGain binding = new GamePlaybackGain(source, owner, sink, initialGain);
        binding.unwatch = source.watch(binding::onChanged);
        try {
            // Close the window between reading the initial gain before prepare and subscribing.
            binding.refresh();
        } catch (RuntimeException error) {
            binding.close();
            throw error;
        }
        return binding;
    }

    private GamePlaybackGain(Source source, Owner owner, Sink sink, float initialGain) {
        this.source = source;
        this.owner = owner;
        this.sink = sink;
        this.applied = initialGain;
    }

    private void onChanged() {
        if (owner.isCurrent()) refresh();
        else owner.post(this::refresh);
    }

    private void refresh() {
        if (closed) return;
        float latest = normalize(source.read());
        if (latest == applied) return;
        sink.gain(latest);
        applied = latest;
    }

    @Override public void close() {
        if (!owner.isCurrent()) throw new IllegalStateException("Detach on the player thread");
        if (closed) return;
        closed = true; // Guard posted callbacks before removing the strongly held listener.
        Runnable remove = unwatch;
        unwatch = null;
        if (remove != null) remove.run();
    }
}
