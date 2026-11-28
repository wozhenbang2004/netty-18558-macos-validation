import io.netty.bootstrap.ServerBootstrap;
import io.netty.buffer.Unpooled;
import io.netty.channel.Channel;
import io.netty.channel.ChannelFuture;
import io.netty.channel.ChannelHandlerContext;
import io.netty.channel.ChannelInboundHandlerAdapter;
import io.netty.channel.ChannelInitializer;
import io.netty.channel.MultiThreadIoEventLoopGroup;
import io.netty.channel.kqueue.KQueue;
import io.netty.channel.kqueue.KQueueIoHandler;
import io.netty.channel.kqueue.KQueueServerSocketChannel;
import io.netty.channel.nio.NioIoHandler;
import io.netty.channel.socket.SocketChannel;
import io.netty.channel.socket.nio.NioServerSocketChannel;
import io.netty.util.ReferenceCountUtil;

import java.net.Socket;
import java.util.concurrent.TimeUnit;

public final class KQueueLoopback {
    public static void main(String[] args) throws Exception {
        if ("disabled".equals(args[0])) {
            System.setProperty("io.netty.transport.noNative", "true");
        }
        boolean available = KQueue.isAvailable();
        if (available != "native".equals(args[0])) {
            throw new AssertionError("Unexpected kqueue availability: " + available, KQueue.unavailabilityCause());
        }
        if ("disabled".equals(args[0]) && !KQueue.unavailabilityCause().getMessage().contains("noNative")) {
            throw new AssertionError("Did not honor the runtime-only disable flag", KQueue.unavailabilityCause());
        }
        if ("missing".equals(args[0])) {
            Throwable cause = KQueue.unavailabilityCause();
            cause.printStackTrace(System.out);
            boolean missingLibrary = false;
            for (Throwable cursor = cause; cursor != null; cursor = cursor.getCause()) {
                if (cursor.getMessage() != null
                        && cursor.getMessage().contains("could not load a native library: netty_transport_native_kqueue")) {
                    missingLibrary = true;
                }
            }
            if (!missingLibrary) {
                throw new AssertionError("Expected an actual missing kqueue library", cause);
            }
        }
        MultiThreadIoEventLoopGroup group = new MultiThreadIoEventLoopGroup(1,
                available ? KQueueIoHandler.newFactory() : NioIoHandler.newFactory());
        try {
            ChannelFuture bind = new ServerBootstrap().group(group)
                    .channel(available ? KQueueServerSocketChannel.class : NioServerSocketChannel.class)
                    .childHandler(new ChannelInitializer<SocketChannel>() {
                        @Override
                        protected void initChannel(SocketChannel channel) {
                            channel.pipeline().addLast(new ChannelInboundHandlerAdapter() {
                                @Override
                                public void channelActive(ChannelHandlerContext ctx) {
                                    ctx.writeAndFlush(Unpooled.wrappedBuffer(new byte[] {42}));
                                }

                                @Override
                                public void channelRead(ChannelHandlerContext ctx, Object msg) {
                                    ReferenceCountUtil.release(msg);
                                }
                            });
                        }
                    }).bind("127.0.0.1", 0);
            bind.get(10, TimeUnit.SECONDS);
            Channel listener = bind.channel();
            try (Socket client = new Socket()) {
                client.connect(listener.localAddress(), 5000);
                client.setSoTimeout(5000);
                if (client.getInputStream().read() != 42) {
                    throw new AssertionError("Loopback server did not send the expected byte");
                }
            } finally {
                listener.close().get(10, TimeUnit.SECONDS);
            }
            System.out.println("PASS: " + args[0] + "; " + (available ? "kqueue" : "NIO") + " loopback");
        } finally {
            group.shutdownGracefully(0, 5, TimeUnit.SECONDS).get(10, TimeUnit.SECONDS);
        }
    }
}
