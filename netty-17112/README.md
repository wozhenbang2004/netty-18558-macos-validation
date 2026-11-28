# Netty kqueue native-image validation

Compares the unmodified Netty 4.2.21.Final artifacts against the same artifacts with only the proposed kqueue initialization metadata added. The Apple Silicon job checks native kqueue loopback, NIO fallback without the native library, and NIO fallback when native transport is explicitly disabled at runtime. This branch does not update upstream Netty.
