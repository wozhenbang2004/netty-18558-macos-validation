# Netty kqueue native-image validation

Compares the unmodified Netty 4.2.21.Final artifacts against the same artifacts with only the proposed kqueue initialization metadata added. The Apple Silicon job checks native kqueue loopback, NIO fallback without the native library, and NIO fallback when native transport is explicitly disabled at runtime. This branch does not update upstream Netty.

The I/O cases use default initialization. The separate timing probe forces build-time initialization of the channel package and checks the runtime disable setting. The missing-library case excludes the classifier, restricts the library search path, and checks the loader failure before running the NIO loopback.
