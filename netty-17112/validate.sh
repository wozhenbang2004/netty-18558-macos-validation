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
javac -cp "$base:$lib:$shared" -d classes KQueueLoopback.java
for variant in baseline patched; do
  c="$base"
  if [ "$variant" = patched ]; then c="$patched"; fi
  for mode in present absent; do
    out="$PWD/results/$variant/$mode"
    mkdir -p "$out"
    cp="$PWD/classes:$c:$shared"
    if [ "$mode" = present ]; then cp="$cp:$lib"; fi
    # Deliberately enable build-time init on the parent package for both variants.
    # The unrelated overrides match the Linux controlled comparison.
    if ! (cd "$out"; native-image -Ob --no-fallback --parallelism=2 -J-Xmx2500m \
         -H:+UnlockExperimentalVMOptions -H:+PrintClassInitialization \
         "-H:IncludeResources=META-INF/native/.*kqueue.*" \
         --initialize-at-build-time=io.netty.channel,io.netty.util.internal.logging \
         --initialize-at-run-time=io.netty.channel.socket.nio,io.netty.channel.ChannelHandlerMask,io.netty.channel.DefaultChannelId \
         -cp "$cp" -o probe KQueueLoopback) >"$out/build.log" 2>&1; then
      printf 'BUILD FAILED %s %s\n' "$variant" "$mode"
      tail -25 "$out/build.log"
      if [ "$variant" = patched ]; then bad=1; fi
      continue
    fi
    if [ "$mode" = present ]; then cases="native disabled"; else cases=missing; fi
    for test_case in $cases; do
      if "$out/probe" "$test_case" >"$out/$test_case.log" 2>&1; then
        printf 'PASS %s %s %s\n' "$variant" "$mode" "$test_case"
      else
        printf 'RUN FAILED %s %s %s\n' "$variant" "$mode" "$test_case"
        cat "$out/$test_case.log"
        if [ "$variant" = patched ]; then bad=1; fi
      fi
    done
  done
done
exit "${bad:-0}"
