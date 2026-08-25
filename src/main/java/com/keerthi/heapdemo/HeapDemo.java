package com.keerthi.heapdemo;

import java.lang.management.ManagementFactory;
import java.util.ArrayList;
import java.util.List;

/**
 * Prints what the JVM thinks its limits are, then optionally allocates until
 * something stops it.
 *
 * The point of the second mode is that "something" is not always an
 * OutOfMemoryError. If the heap is sized above the container's memory limit,
 * the Linux OOM killer reaches the process first: the container dies with exit
 * code 137 and the application log contains nothing at all, because the JVM
 * never got the chance to notice it was short of heap.
 *
 *   java -jar heap-demo.jar report      what the JVM sees
 *   java -jar heap-demo.jar allocate    grow until something intervenes
 */
public final class HeapDemo {

    private static final long MEGABYTE = 1024 * 1024;

    // 8 MiB a step, slow enough to watch and fast enough to finish.
    private static final int CHUNK_MB = 8;

    public static void main(String[] args) {
        String mode = args.length > 0 ? args[0] : "report";

        switch (mode) {
            case "report" -> report();
            case "allocate" -> allocate();
            default -> {
                System.err.println("usage: report | allocate");
                System.exit(2);
            }
        }
    }

    static void report() {
        Runtime runtime = Runtime.getRuntime();

        System.out.println("java.version        " + System.getProperty("java.version"));
        System.out.println("availableProcessors " + runtime.availableProcessors());
        System.out.printf("maxMemory (heap)    %d MiB%n", runtime.maxMemory() / MEGABYTE);
        System.out.printf("totalMemory         %d MiB%n", runtime.totalMemory() / MEGABYTE);

        // The cgroup limit as the kernel sees it, which is the number the OOM
        // killer actually compares against. If the heap above is anywhere near
        // this, the container is going to die.
        cgroupLimit().ifPresentOrElse(
                limit -> {
                    System.out.printf("cgroup limit        %d MiB%n", limit / MEGABYTE);
                    long heapMb = runtime.maxMemory() / MEGABYTE;
                    long limitMb = limit / MEGABYTE;
                    System.out.printf("heap is             %.0f%% of the limit%n",
                            100.0 * heapMb / limitMb);
                    if (heapMb > limitMb * 0.85) {
                        System.out.println();
                        System.out.println("  WARNING: the heap alone is above 85% of the container limit.");
                        System.out.println("  Metaspace, code cache, thread stacks and direct buffers all");
                        System.out.println("  live outside the heap and all count against that limit, so");
                        System.out.println("  this container will be OOMKilled under load.");
                    }
                },
                () -> System.out.println("cgroup limit        not visible (not running in a container?)"));

        System.out.println();
        System.out.println("JVM arguments       " + ManagementFactory.getRuntimeMXBean().getInputArguments());
    }

    /**
     * Reads the memory limit from cgroup v2, then v1.
     *
     * Worth knowing which file: the JVM's own UseContainerSupport reads these
     * too, and a container runtime that exposes neither is one where the JVM
     * falls back to the *host's* memory. That is how a container with a 512Mi
     * limit ends up sizing its heap against 64 GiB of host RAM.
     */
    static java.util.Optional<Long> cgroupLimit() {
        // cgroup v2
        var v2 = readLimit("/sys/fs/cgroup/memory.max");
        if (v2.isPresent()) {
            return v2;
        }
        // cgroup v1
        return readLimit("/sys/fs/cgroup/memory/memory.limit_in_bytes");
    }

    private static java.util.Optional<Long> readLimit(String path) {
        try {
            String raw = java.nio.file.Files.readString(java.nio.file.Path.of(path)).trim();
            // cgroup v2 writes "max" when there is no limit; v1 writes a
            // number so large it is obviously a sentinel.
            if (raw.equals("max")) {
                return java.util.Optional.empty();
            }
            long value = Long.parseLong(raw);
            return value > (1L << 50) ? java.util.Optional.empty() : java.util.Optional.of(value);
        } catch (Exception ignored) {
            return java.util.Optional.empty();
        }
    }

    static void allocate() {
        report();
        System.out.println();
        System.out.println("allocating " + CHUNK_MB + " MiB at a time...");

        List<byte[]> held = new ArrayList<>();
        long allocatedMb = 0;

        // Held in a list on purpose so the garbage collector cannot reclaim
        // any of it. An allocation loop that drops its references proves
        // nothing: the GC simply keeps up and the process runs forever.
        while (true) {
            held.add(new byte[CHUNK_MB * (int) MEGABYTE]);
            allocatedMb += CHUNK_MB;

            System.out.printf("  held %5d MiB   heap used %5d MiB%n",
                    allocatedMb,
                    (Runtime.getRuntime().totalMemory() - Runtime.getRuntime().freeMemory()) / MEGABYTE);

            try {
                Thread.sleep(60);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                return;
            }
        }
    }

    private HeapDemo() {
    }
}
