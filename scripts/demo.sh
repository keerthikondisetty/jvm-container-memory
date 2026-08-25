#!/usr/bin/env bash
#
# Reproduce an OOMKill, then fix it, using the same image both times.
#
# This is the failure behind a line on my CV: production pods restarting every
# few hours with exit code 137 and nothing in the application log. The cause
# was a heap sized above the container's memory limit. The fix was two flags.
#
#   ./scripts/demo.sh

set -Eeuo pipefail
IFS=$'\n\t'

readonly IMAGE="${IMAGE:-jvm-heap-demo:local}"
readonly LIMIT="${LIMIT:-256m}"

blue()  { printf '\n\033[36m%s\033[0m\n' "$*"; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }
red()   { printf '\033[31m%s\033[0m\n' "$*"; }

command -v docker >/dev/null 2>&1 || { echo "docker is required" >&2; exit 1; }
docker info >/dev/null 2>&1 || { echo "the docker daemon is not running" >&2; exit 1; }

if ! docker image inspect "${IMAGE}" >/dev/null 2>&1; then
  blue "building ${IMAGE}"
  docker build -q -t "${IMAGE}" . >/dev/null
fi

# ---------------------------------------------------------------------------

blue "1. The default, with no flags at all"
docker run --rm --memory="${LIMIT}" "${IMAGE}" report
echo
echo "   Java 11+ reads the cgroup limit by itself, so the default is safe."
echo "   It is not, however, the 25% everybody quotes: below roughly 256 MiB"
echo "   the JVM uses MinRAMPercentage, which defaults to 50. Run"
echo "   scripts/measure.sh to see the crossover."

# ---------------------------------------------------------------------------

blue "2. The mistake: -Xmx set larger than the container limit"
echo "   A number that was correct on the VM this service used to run on, and"
echo "   was carried into the container unchanged."
docker run --rm --memory="${LIMIT}" "${IMAGE}" -Xmx512m report 2>/dev/null \
  || docker run --rm --memory="${LIMIT}" --entrypoint java "${IMAGE}" \
       -Xmx512m -jar /app/app.jar report

blue "   now let it allocate"
set +e
docker run --rm --memory="${LIMIT}" --entrypoint java "${IMAGE}" \
  -Xmx512m -jar /app/app.jar allocate 2>&1 | tail -6
status="${PIPESTATUS[0]}"
set -e

echo
if [[ "${status}" == "137" ]]; then
  red "   exit code ${status}"
  echo "   137 is 128 + 9: SIGKILL, from the Linux OOM killer."
  echo "   Note what is NOT above: any OutOfMemoryError, any stack trace, any"
  echo "   mention of Java at all. The JVM believed it had 512 MiB of heap to"
  echo "   play with and was killed by the kernel before it ran out."
else
  echo "   exit code ${status}"
fi

# ---------------------------------------------------------------------------

blue "3. The fix: a percentage of the limit, not a fixed size"
docker run --rm --memory="${LIMIT}" --entrypoint java "${IMAGE}" \
  -XX:MaxRAMPercentage=70 -jar /app/app.jar report

blue "   now let it allocate"
set +e
docker run --rm --memory="${LIMIT}" --entrypoint java "${IMAGE}" \
  -XX:MaxRAMPercentage=70 -XX:+ExitOnOutOfMemoryError -jar /app/app.jar allocate 2>&1 | tail -5
status="${PIPESTATUS[0]}"
set -e

echo
if [[ "${status}" == "3" ]]; then
  green "   exit code ${status}"
  echo "   3 is what -XX:+ExitOnOutOfMemoryError uses, and the log says"
  echo "   \"Terminating due to java.lang.OutOfMemoryError: Java heap space\"."
  echo "   That is a bug report. Exit 137 with an empty log is a mystery."
else
  echo "   exit code ${status}"
  echo "   (expected 3 from ExitOnOutOfMemoryError)"
fi

# ---------------------------------------------------------------------------

blue "Summary"
cat <<'TEXT'
   -Xmx512m with a 256Mi limit   ->  exit 137, empty log, kernel killed it
   MaxRAMPercentage=70           ->  exit 3, OutOfMemoryError named in the log

   137 is 128+9, a SIGKILL from outside the process. 3 is the JVM choosing to
   stop because it ran out of heap and saying so. Only one of those can be
   debugged from the logs you already have.

   Why 70 and not 90: the heap is not all the JVM allocates. Metaspace, the
   code cache, thread stacks and direct byte buffers live outside it and all
   count against the container limit. Leaving 30% is not waste, it is the
   room those need.
TEXT
