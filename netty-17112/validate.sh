#!/usr/bin/env bash
set -eu
test "$(uname -s):$(uname -m)" = Darwin:arm64
sw_vers
native-image --version
clang --version
v=4.2.21.Final
mkdir -p classes jars results
for a in netty-common netty-buffer netty-transport netty-resolver netty-transport-native-unix-common netty-transport-classes-kqueue netty-transport-native-kqueue; do
  suffix=
  if [ "$a" = netty-transport-native-kqueue ]; then suffix=-osx-aarch_64; fi
  jar="$a-$v$suffix.jar"
  curl -fsSL --retry 3 "https://repo.maven.apache.org/maven2/io/netty/$a/$v/$jar" -o "jars/$jar"
done
base="$(pwd)/jars/netty-transport-classes-kqueue-$v.jar"
lib="$(pwd)/jars/netty-transport-native-kqueue-$v-osx-aarch_64.jar"
patched="$(pwd)/results/netty-transport-classes-kqueue-$v.jar"
prop=META-INF/native-image/io.netty/netty-transport-classes-kqueue/native-image.properties
mkdir -p "results/$(dirname "$prop")"
cp native-image.properties "results/$prop"
cp "$base" "$patched"
jar --update --file "$patched" -C results "$prop"
shared="$(find "$PWD/jars" -type f ! -name 'netty-transport-classes-kqueue-*' ! -name 'netty-transport-native-kqueue-*' -print | paste -sd: -)"
cat > KQueueDiagnostic.java <<'JAVA'
public final class KQueueDiagnostic {
    public static void main(String[] args) {
        try {
            KQueueLoopback.main(args);
        } catch (Throwable failure) {
            for (Throwable cause = failure; cause != null; cause = cause.getCause()) {
                System.err.println(cause.getClass().getName());
                System.err.println(cause.getMessage());
                for (Throwable suppressed : cause.getSuppressed()) {
                    System.err.print("Suppressed: ");
                    System.err.println(suppressed.getClass().getName());
                    System.err.println(suppressed.getMessage());
                }
            }
            System.exit(1);
        }
    }
}
JAVA
javac -cp "$base:$lib:$shared" -d classes KQueueLoopback.java KQueueInitProbe.java KQueueDiagnostic.java
mkdir -p "$PWD/results/empty-library-path" "$PWD/results/agent-metadata"
# Collect only from the ordinary JVM on the packaged native-transport path.
java --enable-native-access=ALL-UNNAMED \
  "-agentlib:native-image-agent=config-output-dir=$PWD/results/agent-metadata" \
  -cp "$PWD/classes:$base:$lib:$shared" KQueueDiagnostic native
test -s "$PWD/results/agent-metadata/reachability-metadata.json" || \
  test -s "$PWD/results/agent-metadata/jni-config.json"
find "$PWD/results/agent-metadata" -type f -print
for variant in baseline patched; do
  c="$base"
  if [ "$variant" = patched ]; then c="$patched"; fi
  for mode in present absent; do
    out="$PWD/results/$variant/$mode"
    mkdir -p "$out"
    cp="$PWD/classes:$c:$shared"
    extra=()
    if [ "$mode" = present ]; then
      cp="$cp:$lib"
      # Same runtime-generated fixture metadata for both baselines; absent and timing arms are unchanged.
      extra=("-H:ConfigurationFileDirectories=$PWD/results/agent-metadata")
    fi
    # Full I/O uses the default initialization policy; allow embedding the classifier resource when present.
    if ! (cd "$out"; native-image -Ob --no-fallback --parallelism=2 -J-Xmx2500m \
         -H:+UnlockExperimentalVMOptions -H:+PrintClassInitialization \
         -H:+SharedArenaSupport "-H:IncludeResources=META-INF/native/.*kqueue.*" \
         ${extra[@]+"${extra[@]}"} \
         -cp "$cp" -o probe KQueueDiagnostic) >"$out/build.log" 2>&1; then
      printf 'BUILD FAILED %s %s\n' "$variant" "$mode"
      tail -25 "$out/build.log"
      if [ "$variant" = patched ]; then bad=1; fi
      continue
    fi
    if [ "$mode" = present ]; then cases="native disabled"; else cases=missing; fi
    for test_case in $cases; do
      if env -u DYLD_LIBRARY_PATH -u DYLD_FALLBACK_LIBRARY_PATH "$out/probe" \
           "-Djava.library.path=$PWD/results/empty-library-path" "$test_case" >"$out/$test_case.log" 2>&1; then
        printf 'PASS %s %s %s\n' "$variant" "$mode" "$test_case"
        cat "$out/$test_case.log"
      else
        printf 'RUN FAILED %s %s %s\n' "$variant" "$mode" "$test_case"
        cat "$out/$test_case.log"
        if [ "$variant" = patched ]; then bad=1; fi
      fi
    done
  done
done
# An independent small probe compares initialization timing without bringing up the Netty pipeline.
for variant in baseline patched; do
  c="$base"
  if [ "$variant" = patched ]; then c="$patched"; fi
  out="$PWD/results/$variant/timing"
  mkdir -p "$out"
  cp="$PWD/classes:$c:$shared"
  if ! (cd "$out"; native-image -Ob --no-fallback --parallelism=2 -J-Xmx2500m \
          -H:+UnlockExperimentalVMOptions -H:+PrintClassInitialization \
          --initialize-at-build-time=io.netty.channel,io.netty.util.internal.logging \
          --initialize-at-run-time=io.netty.channel.socket.nio,io.netty.channel.ChannelHandlerMask,io.netty.channel.DefaultChannelId \
          -cp "$cp" -o timing KQueueInitProbe) >"$out/build.log" 2>&1; then
    printf 'TIMING BUILD FAILED %s\n' "$variant"
    tail -45 "$out/build.log"
    bad=1
    continue
  fi
  grep -h '^io.netty.channel.kqueue.KQueue,' "$out"/reports/class_initialization_report*.csv || true
  if env -u DYLD_LIBRARY_PATH -u DYLD_FALLBACK_LIBRARY_PATH "$out/timing" \
       "-Djava.library.path=$PWD/results/empty-library-path" >"$out/run.log" 2>&1; then
    printf 'TIMING PASS %s\n' "$variant"
    if [ "$variant" = baseline ]; then bad=1; fi
  else
    printf 'TIMING RUN FAILED %s\n' "$variant"
    if [ "$variant" = patched ] || ! grep -q 'KQueue did not read the runtime noNative setting' "$out/run.log"; then bad=1; fi
  fi
  cat "$out/run.log"
done
exit "${bad:-0}"
