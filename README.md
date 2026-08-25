# jvm-container-memory

[![ci](https://github.com/keerthikondisetty/jvm-container-memory/actions/workflows/ci.yml/badge.svg)](https://github.com/keerthikondisetty/jvm-container-memory/actions/workflows/ci.yml) [![licence](https://img.shields.io/badge/licence-MIT-blue.svg)](LICENSE)

Why Java containers get OOMKilled with **nothing in the application log**, and
the two flags that fix it.

This is a failure I actually chased down in production: pods restarting every
few hours, exit code 137, and no `OutOfMemoryError` anywhere. This repository
reproduces it in about a minute.

```bash
make demo
```

## What you see

```
2. The mistake: -Xmx set larger than the container limit

maxMemory (heap)    512 MiB
cgroup limit        256 MiB
heap is             200% of the limit

  WARNING: the heap alone is above 85% of the container limit.

   now let it allocate
  held   464 MiB   heap used   468 MiB

   exit code 137
```

**137 is 128 + 9: SIGKILL.** The Linux OOM killer, not the JVM. Note what is
missing: no `OutOfMemoryError`, no stack trace, no mention of Java at all. The
JVM believed it had 512 MiB of heap and was killed by the kernel before it ran
out, so it never got the chance to complain.

That is the whole problem. The pod's own logs cannot tell you what happened,
because the process was killed from outside.

With the fix:

```
3. The fix: a percentage of the limit, not a fixed size

maxMemory (heap)    174 MiB
cgroup limit        256 MiB
heap is             68% of the limit

Terminating due to java.lang.OutOfMemoryError: Java heap space

   exit code 3
```

Exit 3 with the reason in the log is a bug report. Exit 137 with an empty log
is a mystery, and it is usually blamed on Kubernetes.

## The measurement people get wrong

Everyone quotes "the JVM defaults to 25% of the container limit". That is
`MaxRAMPercentage`, and it is only half the story:

```bash
./scripts/measure.sh
```

```
limit     heap        share     flag in effect
128m      61Mi        47%       MinRAMPercentage (50)
256m      121Mi       47%       MinRAMPercentage (50)
384m      121Mi       31%       MaxRAMPercentage (25)
512m      123Mi       24%       MaxRAMPercentage (25)
1g        247Mi       24%       MaxRAMPercentage (25)
2g        512Mi       25%       MaxRAMPercentage (25)
```

Below roughly 256 MiB the JVM applies **`MinRAMPercentage`, which defaults to
50**. The crossover is not where most write-ups put it, and the half that is
wrong is the small containers, which is exactly where memory is tight enough
to matter.

Those numbers came from running it, not from a blog post. CI asserts both ends
so the table cannot quietly go stale.

## The fix, and why those numbers

```dockerfile
ENV JAVA_TOOL_OPTIONS="-XX:MaxRAMPercentage=70 -XX:+ExitOnOutOfMemoryError"
```

**A percentage, never a fixed `-Xmx`.** The JVM reads the cgroup limit, so a
percentage follows the limit wherever the image is deployed. A hard-coded
`-Xmx512m` is correct exactly once: on the machine it was measured on. Move
that image to a namespace with tighter limits and it dies, silently.

**70, not 90.** The heap is not all the JVM allocates:

| Region | Lives outside the heap? | Counts against the container limit? |
|---|---|---|
| Heap | no | yes |
| Metaspace | yes | yes |
| Code cache (JIT) | yes | yes |
| Thread stacks | yes | yes |
| Direct byte buffers | yes | yes |
| GC structures | yes | yes |

The kernel compares **total resident memory** against the cgroup limit, not
your heap setting. The 30% you leave behind is not waste; it is where
everything in rows 2 to 6 lives.

**`ExitOnOutOfMemoryError`.** Without it, heap exhaustion can leave the process
alive but useless: still accepting TCP connections, still passing a naive
health check, while every request times out. A dead pod gets replaced. A
half-dead one keeps taking traffic.

## In Kubernetes

`k8s/deployment.yaml` has both variants against the same image.

```bash
kubectl apply -f k8s/deployment.yaml
kubectl describe pod <broken-pod> | grep -A3 "Last State"
```

```
Last State:  Terminated
  Reason:    OOMKilled
  Exit Code: 137
```

and `kubectl logs --previous` shows the allocation counter stopping mid-line
with no error after it.

One more decision in there, in a comment on the manifest:

```yaml
resources:
  requests:
    memory: 256Mi
  limits:
    memory: 256Mi
```

**Requests equal limits for memory, deliberately.** Memory is not
compressible: a pod cannot be throttled back into its request the way it can
for CPU. Set the request lower and the scheduler packs the node using the
smaller number, then the kernel kills something when everyone grows into the
larger one. Equal values also place the pod in the `Guaranteed` QoS class,
which is evicted last.

## What CI asserts

A README describing a failure nobody re-runs is a README that quietly stops
being true, so the pipeline proves every claim on this page:

- the default heap is ~121 MiB under a 256Mi limit (MinRAMPercentage)
- and ~512 MiB under 2Gi (MaxRAMPercentage)
- `-Xmx512m` under a 256Mi limit exits **137**
- and its log contains **no** `OutOfMemoryError`, asserted, because that
  absence is the entire point
- `MaxRAMPercentage=70` exits **3** with the error named in the log

## Reading the numbers yourself

```bash
make report                          # what the JVM sees under 256Mi
docker run --rm --memory=256m --entrypoint java jvm-heap-demo:local \
  -XX:+PrintFlagsFinal -version | grep -E "MaxHeapSize|RAMPercentage"
```

`PrintFlagsFinal` is the one to remember in an interview: it prints what the
JVM actually decided, with `{ergonomic}` next to anything it chose for you.

## Layout

```
src/main/java/...HeapDemo.java   reports limits, or allocates until stopped
scripts/demo.sh                  the broken and fixed runs, side by side
scripts/measure.sh               default heap across container sizes
k8s/deployment.yaml              the same lesson in Kubernetes
```

## Licence

MIT.
