package com.kanghanvalley.pos_mobile;

import java.io.Closeable;
import java.io.IOException;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

/** JVM regression for the exact guard used by PrinterDiagnosticChannel.
 * Fake closeables exercise lifecycle interleavings; this is not Bluetooth hardware evidence.
 */
public final class Fnd04DiagnosticSocketGuardTest {
    private static final class FakeSocket implements Closeable {
        private final CountDownLatch closed = new CountDownLatch(1);
        private final AtomicInteger closeCalls = new AtomicInteger();
        private final boolean failFirstClose;

        FakeSocket() {
            this(false);
        }

        FakeSocket(boolean failFirstClose) {
            this.failFirstClose = failFirstClose;
        }

        @Override
        public void close() throws IOException {
            if (closeCalls.incrementAndGet() == 1 && failFirstClose) {
                throw new IOException("synthetic failed close");
            }
            closed.countDown();
        }

        void awaitClose() throws InterruptedException {
            check(closed.await(3, TimeUnit.SECONDS), "socket was not closed");
        }
    }

    public static void main(String[] args) throws Exception {
        closesBeforeSocketPublication();
        closesPublishedAttempt();
        deadlineClosesPublishedAttempt();
        failedImmediateCloseRetainsDeadline();
        failedWorkerReleaseRecoversAfterDeadline();
        lateReleaseCannotClearNewAttempt();
        concurrentCloseAndPublication();
        System.out.println("7 FND04 diagnostic socket lifecycle regressions passed");
    }

    private static void closesBeforeSocketPublication() throws Exception {
        DiagnosticSocketGuard guard = new DiagnosticSocketGuard(1, TimeUnit.DAYS);
        FakeSocket socket = new FakeSocket();
        CountDownLatch ready = new CountDownLatch(1);
        CountDownLatch publish = new CountDownLatch(1);
        AtomicBoolean connectStarted = new AtomicBoolean();
        AtomicReference<Throwable> failure = new AtomicReference<>();
        Thread worker = new Thread(() -> {
            try {
                ready.countDown();
                check(publish.await(3, TimeUnit.SECONDS), "publication latch timed out");
                if (guard.publish(socket)) {
                    connectStarted.set(true);
                }
            } catch (Throwable error) {
                failure.set(error);
            } finally {
                guard.release(socket);
            }
        });
        worker.start();
        try {
            check(ready.await(3, TimeUnit.SECONDS), "worker not ready");
            guard.close();
            publish.countDown();
            join(worker);
            check(failure.get() == null, "publication after shutdown threw: " + failure.get());
            check(!connectStarted.get(), "closed guard admitted new I/O");
            socket.awaitClose();
        } finally {
            publish.countDown();
            guard.close();
            join(worker);
        }
        System.out.println("PASS close before publication rejects and releases socket");
    }

    private static void closesPublishedAttempt() throws Exception {
        FakeSocket socket = new FakeSocket();
        try (DiagnosticSocketGuard guard = new DiagnosticSocketGuard(1, TimeUnit.DAYS)) {
            check(guard.publish(socket), "socket rejected unexpectedly");
            guard.close();
            socket.awaitClose();
            check(guard.isClosed(), "guard did not close");
            guard.release(socket);
        }
        System.out.println("PASS shutdown closes published attempt immediately");
    }

    private static void deadlineClosesPublishedAttempt() throws Exception {
        FakeSocket socket = new FakeSocket();
        try (DiagnosticSocketGuard guard = new DiagnosticSocketGuard(25, TimeUnit.MILLISECONDS)) {
            check(guard.publish(socket), "socket rejected unexpectedly");
            // Simulated blocked connect/write can only make progress after close.
            socket.awaitClose();
            guard.release(socket);
        }
        System.out.println("PASS watchdog bounds a simulated blocked attempt");
    }

    private static void failedImmediateCloseRetainsDeadline() throws Exception {
        FakeSocket socket = new FakeSocket(true);
        try (DiagnosticSocketGuard guard = new DiagnosticSocketGuard(500, TimeUnit.MILLISECONDS)) {
            check(guard.publish(socket), "socket rejected unexpectedly");
            guard.close();
            socket.awaitClose();
            check(socket.closeCalls.get() >= 2, "watchdog lost after a failed close");
        }
        System.out.println("PASS failed immediate close retains scheduled watchdog");
    }

    private static void failedWorkerReleaseRecoversAfterDeadline() throws Exception {
        FakeSocket first = new FakeSocket(true);
        FakeSocket next = new FakeSocket();
        try (DiagnosticSocketGuard guard = new DiagnosticSocketGuard(1000, TimeUnit.MILLISECONDS)) {
            check(guard.publish(first), "original attempt rejected");
            // Simulate worker finally: its first socket close fails, then it returns.
            // No worker release is called again for this socket.
            guard.release(first);
            check(first.closeCalls.get() == 1, "test did not exercise failed worker close");
            first.awaitClose();
            // The fake close latch can fire just before guard cleanup runs. Allow
            // scheduling of that callback, not a production retry or print send.
            boolean accepted = false;
            long waitUntil = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
            while (!accepted && System.nanoTime() < waitUntil) {
                try {
                    accepted = guard.publish(next);
                } catch (IllegalStateException occupied) {
                    Thread.sleep(5);
                }
            }
            check(first.closeCalls.get() >= 2, "deadline did not close first socket");
            check(accepted, "successful watchdog close left the guard permanently occupied");
            guard.release(next);
            next.awaitClose();
        }
        System.out.println("PASS failed worker close recovers after successful watchdog close");
    }

    private static void lateReleaseCannotClearNewAttempt() throws Exception {
        FakeSocket first = new FakeSocket();
        FakeSocket second = new FakeSocket();
        FakeSocket third = new FakeSocket();
        try (DiagnosticSocketGuard guard = new DiagnosticSocketGuard(1, TimeUnit.DAYS)) {
            check(guard.publish(first), "original attempt rejected");
            guard.release(first);
            check(guard.publish(second), "new manual attempt rejected");
            // Models a deadline callback already racing with release of first:
            // it completes late, after second became active.
            Thread late = new Thread(() -> guard.release(first));
            late.start();
            join(late);
            boolean occupied = false;
            try {
                guard.publish(third);
            } catch (IllegalStateException expected) {
                occupied = true;
            }
            check(occupied, "stale release cleared a newer active socket");
            check(second.closeCalls.get() == 0, "stale release closed the new socket");
            guard.release(second);
            check(guard.publish(third), "completed second attempt did not release guard");
            guard.release(third);
        }
        System.out.println("PASS stale release cannot clear or close newer manual attempt");
    }

    private static void concurrentCloseAndPublication() throws Exception {
        for (int i = 0; i < 32; i++) {
            DiagnosticSocketGuard guard = new DiagnosticSocketGuard(1, TimeUnit.DAYS);
            FakeSocket socket = new FakeSocket();
            CountDownLatch start = new CountDownLatch(1);
            AtomicReference<Throwable> failure = new AtomicReference<>();
            Thread worker = new Thread(() -> {
                try {
                    check(start.await(3, TimeUnit.SECONDS), "race latch timed out");
                    if (guard.publish(socket)) {
                        socket.awaitClose();
                    }
                } catch (Throwable error) {
                    failure.set(error);
                } finally {
                    guard.release(socket);
                }
            });
            worker.start();
            try {
                start.countDown();
                guard.close();
                join(worker);
                check(failure.get() == null, "publication/close race failed: " + failure.get());
                socket.awaitClose();
            } finally {
                guard.close();
                join(worker);
            }
        }
        System.out.println("PASS 32 concurrent publication/close interleavings");
    }

    private static void join(Thread worker) throws InterruptedException {
        worker.join(3000);
        check(!worker.isAlive(), "worker did not finish");
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
