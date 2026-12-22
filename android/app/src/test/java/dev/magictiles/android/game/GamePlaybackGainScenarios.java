package dev.magictiles.android.game;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ConcurrentLinkedQueue;

/** Same synthetic checks are executable on the host JDK and by Gradle's JUnit wrapper. */
public final class GamePlaybackGainScenarios {
    private static final class TestOwner implements GamePlaybackGain.Owner {
        private final Thread current = Thread.currentThread();
        private final ConcurrentLinkedQueue<Runnable> posted = new ConcurrentLinkedQueue<>();
        @Override public boolean isCurrent() { return Thread.currentThread() == current; }
        @Override public void post(Runnable action) { posted.add(action); }
        void drain() { for (Runnable next; (next = posted.poll()) != null; ) next.run(); }
    }
    private static final class Store implements GamePlaybackGain.Source {
        volatile float value;
        volatile Runnable observer;
        int removed;
        Store(float initial) { value = initial; }
        @Override public float read() { return value; }
        @Override public Runnable watch(Runnable callback) {
            require(observer == null, "Registered twice");
            observer = callback;
            return () -> { observer = null; removed++; };
        }
        void set(float value) {
            this.value = value;
            Runnable callback = observer;
            if (callback != null) callback.run();
        }
    }
    private static final class Player implements GamePlaybackGain.Sink {
        final TestOwner owner;
        final List<Float> applied = new ArrayList<>();
        boolean released;
        float volume;
        Player(TestOwner owner, float startupGain) {
            this.owner = owner;
            this.volume = GamePlaybackGain.normalize(startupGain);
        }
        @Override public void gain(float value) {
            require(owner.isCurrent(), "Wrong sink thread");
            require(!released, "Gain after release");
            volume = value;
            applied.add(value);
        }
    }
    private static void require(boolean value,String detail){
        if(!value)throw new AssertionError(detail);
    }
    private static void worker(Runnable action) throws InterruptedException {
        var err = new java.util.concurrent.atomic.AtomicReference<Throwable>();
        var th = new Thread(() -> { try { action.run(); } catch (Throwable t) { err.set(t); } });
        th.start();
        th.join();
        if (err.get()!=null) throw new AssertionError(err.get());
    }

    public static void startupLevelsAndNoInitialDuplicate(){
        for(float level:new float[]{0f,.5f,1f}){
            TestOwner owner=new TestOwner(); Store source=new Store(level);
            Player sink=new Player(owner,source.read());
            try(var binding=GamePlaybackGain.attach(source,owner,sink,sink.volume)){
                require(sink.volume==level,"Wrong startup gain");
                require(sink.applied.isEmpty(),"Repeated startup gain");
            }
        }
    }
    public static void updatesOnOwnerAndCaptureReadSubscribeGap(){
        TestOwner owner=new TestOwner(); Store store=new Store(.5f);
        Player sink=new Player(owner,1f);
        try(var binding=GamePlaybackGain.attach(store,owner,sink,sink.volume)){
            require(sink.applied.equals(List.of(.5f)),"Initial read after registration");
            store.set(.5f);store.set(0f);store.set(0f);store.set(1f);
            require(sink.applied.equals(List.of(.5f,0f,1f)),"Updates not deduplicated");
        }
    }
    public static void queuedUpdatesUseLatestValueOnPlayerThread() throws InterruptedException{
        TestOwner owner=new TestOwner(); Store store=new Store(1f); Player sink=new Player(owner,1f);
        try(var binding=GamePlaybackGain.attach(store,owner,sink,sink.volume)){
            worker(()->{store.set(.5f);store.set(0f);});
            require(sink.applied.isEmpty(),"Sink called on worker");
            owner.drain();
            require(sink.applied.equals(List.of(0f)),"Read a stale queued value");
        }
    }
    public static void unsubscribeBeforeReleaseIgnoresQueuedAndLateCallbacks() throws InterruptedException{
        TestOwner owner=new TestOwner(); Store store=new Store(1f); Player sink=new Player(owner,1f);
        var binding=GamePlaybackGain.attach(store,owner,sink,sink.volume);
        Runnable late=store.observer;
        worker(()->store.set(0f));
        require(sink.applied.isEmpty(),"Worker delivered early");
        binding.close();binding.close();
        require(store.removed==1&&store.observer==null,"Incorrect unsubscribe");
        sink.released=true;
        worker(late);
        owner.drain();
        require(sink.applied.isEmpty(),"Late callback touched released player");
        Player next=new Player(owner,store.read());
        try(var nextBinding=GamePlaybackGain.attach(store,owner,next,next.volume)){
            store.set(.5f);
            require(next.applied.equals(List.of(.5f))&&sink.applied.isEmpty(),"Update went to wrong player");
        }
    }
    public static void invalidGainFallsBackWithoutWritingBack(){
        for(float fault:new float[]{Float.NaN,Float.NEGATIVE_INFINITY,Float.POSITIVE_INFINITY})
            require(GamePlaybackGain.normalize(fault)==1f,"Invalid preference fallback");
        require(GamePlaybackGain.normalize(-.25f)==0f,"Lower clamp");
        require(GamePlaybackGain.normalize(1.25f)==1f,"Upper clamp");
        TestOwner owner=new TestOwner(); Store store=new Store(Float.NaN); Player sink=new Player(owner,1f);
        try(var binding=GamePlaybackGain.attach(store,owner,sink,sink.volume)){
            require(Float.isNaN(store.value),"Unexpected migration write");
            require(sink.volume==1f,"Nonfinite volume forwarded to sink");
        }
    }

    public static void main(String[] args) throws InterruptedException {
        startupLevelsAndNoInitialDuplicate();
        updatesOnOwnerAndCaptureReadSubscribeGap();
        queuedUpdatesUseLatestValueOnPlayerThread();
        unsubscribeBeforeReleaseIgnoresQueuedAndLateCallbacks();
        invalidGainFallsBackWithoutWritingBack();
        System.out.println("PASS: 5 Java/JVM gain adapter scenarios; no Android runtime or sound output.");
    }
}
