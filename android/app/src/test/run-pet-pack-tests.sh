#!/usr/bin/env bash
# Direct JVM tests: no Android Gradle plugin, NDK, network, or generated project files.
set -euo pipefail
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
cd -- "$repo"
if [[ -z "${KOTLIN_COMPILER_LIB:-}" ]]; then
  shopt -s nullglob
  compilers=("${HOME:?}"/.gradle/wrapper/dists/gradle-*-all/*/gradle-*/lib/kotlin-compiler-embeddable-*.jar)
  if (( ${#compilers[@]} == 0 )); then
    printf '%s\n' 'Set KOTLIN_COMPILER_LIB to a Gradle/Kotlin lib directory containing kotlin-compiler-embeddable and kotlin-stdlib.' >&2
    exit 1
  fi
  KOTLIN_COMPILER_LIB="${compilers[0]%/*}"
fi
stdlibs=("$KOTLIN_COMPILER_LIB"/kotlin-stdlib-[0-9]*.jar)
classpath="${stdlibs[0]}:${JUNIT_JAR:-/usr/share/java/junit4.jar}:${HAMCREST_JAR:-/usr/share/java/hamcrest-core.jar}"
compiler_args=(-classpath "$classpath")
# Match the Android test compile classpath when public stubs are available.
# Do not put Android's non-executable stubs on the host JVM runtime path.
android_jar="${ANDROID_36_JAR:-${ANDROID_35_JAR:-}}"
if [[ -n "$android_jar" ]]; then
  compiler_args=(-no-jdk -classpath "$android_jar:$classpath")
fi
output="$(mktemp -d /tmp/dragonbone-pet-jvm.XXXXXXXX)"
# mktemp is checked before removal; never remove a caller-supplied or computed project path.
trap 'case "$output" in /tmp/dragonbone-pet-jvm.????????) rm -rf -- "$output" ;; esac' EXIT
sources=android/app/src/main/kotlin/com/longu/ll
tests=android/app/src/test/kotlin/com/longu/ll
java -cp "$KOTLIN_COMPILER_LIB/*" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler \
  -no-stdlib -no-reflect -jvm-target 17 "${compiler_args[@]}" -d "$output" \
  "$sources/PetPackRules.kt" "$sources/PetPackArchive.kt" "$sources/PetPackShimeji.kt" "$sources/PetPackPreviewPlan.kt" "$sources/PetPackLibrary.kt" \
  "$sources/PetPackDafeiyu.kt" "$sources/PetPackCodex.kt" "$sources/PetSpriteTransform.kt" \
  "$sources/PetAnimationClock.kt" "$sources/PetMotionEngine.kt" "$sources/PetFramePacer.kt" "$sources/PetFrameLayout.kt" "$sources/PetDirectionalFrames.kt" \
  "$sources/PetInteractionLearning.kt" "$sources/PetTaskReaction.kt" "$sources/PetMesh3D.kt" "$sources/PetPoseClock3D.kt" \
  "$tests/PetPackArchiveTest.kt" "$tests/PetPackShimejiTest.kt" "$tests/PetPackPreviewPlanTest.kt" "$tests/PetPackLibraryTest.kt" \
  "$tests/PetPackDafeiyuTest.kt" "$tests/PetPackCodexTest.kt" "$tests/PetPackCodexArchiveTest.kt" "$tests/PetSpriteTransformTest.kt" \
  "$tests/PetAnimationClockTest.kt" "$tests/PetMotionEngineTest.kt" "$tests/PetFramePacerTest.kt" "$tests/PetFrameLayoutTest.kt" "$tests/PetDirectionalFramesTest.kt" \
  "$tests/PetInteractionLearningTest.kt" "$tests/PetTaskReactionTest.kt" \
  "$tests/PetGaitPlaybackTest.kt" "$tests/PetMesh3DTest.kt"
properties=()
if [[ -n "${1:-}" ]]; then properties+=("-Dpet.shimeji.sample=$1"); fi
java "${properties[@]}" -cp "$output:android/app/src/test/resources:$classpath" org.junit.runner.JUnitCore \
  com.longu.ll.PetPackArchiveTest com.longu.ll.PetPackShimejiTest com.longu.ll.PetPackPreviewPlanTest com.longu.ll.PetPackLibraryTest \
  com.longu.ll.PetPackDafeiyuTest com.longu.ll.PetPackCodexTest com.longu.ll.PetPackCodexArchiveTest com.longu.ll.PetSpriteTransformTest \
  com.longu.ll.PetAnimationClockTest com.longu.ll.PetMotionEngineTest com.longu.ll.PetFramePacerTest com.longu.ll.PetFrameLayoutTest com.longu.ll.PetDirectionalFramesTest \
  com.longu.ll.PetInteractionLearningTest com.longu.ll.PetTaskReactionTest \
  com.longu.ll.PetGaitPlaybackTest com.longu.ll.PetMesh3DTest
