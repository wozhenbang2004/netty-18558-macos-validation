import io.netty.channel.kqueue.KQueue;

public final class KQueueInitProbe {
    public static void main(String[] args) {
        System.setProperty("io.netty.transport.noNative", "true");
        if (KQueue.isAvailable()) {
            throw new AssertionError("KQueue ignored the runtime noNative setting");
        }
        Throwable cause = KQueue.unavailabilityCause();
        if (!(cause instanceof UnsupportedOperationException)
                || !cause.getMessage().contains("io.netty.transport.noNative")) {
            throw new AssertionError("KQueue did not read the runtime noNative setting", cause);
        }
        System.out.println("KQueue observes the runtime noNative setting");
    }
}
