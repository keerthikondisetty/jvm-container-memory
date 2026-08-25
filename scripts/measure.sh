#!/usr/bin/env bash
#
# Measure the JVM's default heap across container memory limits.
#
# Worth running rather than quoting a blog post: the widely repeated claim is
# "the JVM defaults to 25% of the container limit", and that is only true
# above a threshold. Below it the JVM uses MinRAMPercentage, which defaults to
# 50%, and the crossover is not where most people assume.

set -Eeuo pipefail
IFS=$'\n\t'

readonly IMAGE="${IMAGE:-jvm-heap-demo:local}"

docker image inspect "${IMAGE}" >/dev/null 2>&1 || {
  echo "building ${IMAGE}" >&2
  docker build -q -t "${IMAGE}" . >/dev/null
}

printf '%-8s  %-10s  %-8s  %s\n' "limit" "heap" "share" "flag in effect"
printf '%-8s  %-10s  %-8s  %s\n' "-----" "----" "-----" "--------------"

for limit in 128m 256m 384m 512m 768m 1g 2g 4g; do
  report=$(docker run --rm --memory="${limit}" "${IMAGE}" report 2>/dev/null)

  heap=$(awk '/maxMemory/ {print $3}' <<<"${report}")
  # "cgroup limit        256 MiB" -- the number is the third field.
  cgroup=$(awk '/^cgroup limit/ {print $3}' <<<"${report}")

  if [[ -z "${heap}" || -z "${cgroup}" || ! "${cgroup}" =~ ^[0-9]+$ ]]; then
    printf '%-8s  %-10s  %-8s  %s\n' "${limit}" "${heap:-?}Mi" "?" "could not read the limit"
    continue
  fi

  share=$(( 100 * heap / cgroup ))
  if (( share > 40 )); then
    flag="MinRAMPercentage (50)"
  else
    flag="MaxRAMPercentage (25)"
  fi

  printf '%-8s  %-10s  %-8s  %s\n' "${limit}" "${heap}Mi" "${share}%" "${flag}"
done

cat <<'TEXT'

The JVM applies MinRAMPercentage below a threshold and MaxRAMPercentage above
it, and both are defaults you did not choose. Neither is wrong, but "we get
25%" is only half true, and the half that is false is the small containers --
which is exactly where memory is tight enough to matter.
TEXT
