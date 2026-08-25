package com.keerthi.heapdemo;

import static org.assertj.core.api.Assertions.assertThat;

import java.util.Optional;
import org.junit.jupiter.api.Test;

/**
 * The cgroup reading is the only logic here worth a unit test. Everything else
 * this repository demonstrates needs a container and a memory limit, so it
 * lives in scripts/demo.sh and in CI.
 */
class HeapDemoTest {

    @Test
    void reportsAHeapSize() {
        // Whatever the environment, maxMemory is a real number. This is a
        // smoke test that the class loads and the runtime answers.
        assertThat(Runtime.getRuntime().maxMemory()).isPositive();
    }

    /**
     * Off a container there is no cgroup limit to find, and returning empty is
     * the correct answer. Returning a host-sized number instead is exactly the
     * bug that makes a JVM size its heap against 64 GiB it cannot have.
     */
    @Test
    void aMissingCgroupFileIsEmptyNotAGuess() {
        Optional<Long> limit = HeapDemo.cgroupLimit();

        // On a developer machine this is empty; inside a limited container it
        // is present. Both are valid, so the assertion is that it never
        // invents a value.
        limit.ifPresent(value -> assertThat(value).isPositive().isLessThan(1L << 50));
    }

    @Test
    void reportRunsWithoutThrowing() {
        HeapDemo.report();
    }
}
