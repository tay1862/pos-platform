package com.kanghanvalley.pos_mobile;

import java.io.Closeable;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;

/**
 * Diagnostic-only socket lifetime. Publishing a socket and installing its
 * watchdog are atomic with respect to shutdown. Never hold this monitor while
 * calling blocking connect, write, flush, or close.
 */
final class DiagnosticSocketGuard implements AutoCloseable {
    private final ScheduledExecutorService watchdog =
            Executors.newSingleThreadScheduledExecutor();
    private final long timeout;
    private final TimeUnit unit;

    private boolean closed;
    private Closeable active;
    private ScheduledFuture<?> activeTimeout;

    DiagnosticSocketGuard(long timeout, TimeUnit unit) {
        this.timeout = timeout;
        this.unit = unit;
    }

    synchronized boolean isClosed() {
        return closed;
    }

    synchronized boolean publish(Closeable socket) {
        if (closed) {
            return false; // The caller still owns and must close this socket.
        }
        if (active != null) {
            throw new IllegalStateException("Diagnostic socket already active");
        }
        // A concurrent close cannot shut down the scheduler between these steps.
        // A successful watchdog close also releases this exact socket. The channel
        // separately keeps its worker busy until the attempt itself returns.
        activeTimeout = watchdog.schedule(() -> release(socket), timeout, unit);
        active = socket;
        return true;
    }

    void release(Closeable socket) {
        // Keep its watchdog installed until close returns.
        if (!closeQuietly(socket)) {
            // A failed close must not remove the watchdog or admit another socket.
            return;
        }
        synchronized (this) {
            // A late watchdog/worker completion must not clear a newer attempt.
            if (active == socket) {
                activeTimeout.cancel(false);
                activeTimeout = null;
                active = null;
            }
        }
    }

    @Override
    public void close() {
        final Closeable socket;
        synchronized (this) {
            if (closed) {
                return;
            }
            closed = true;
            socket = active;
        }
        try {
            // Close interrupts Android BluetoothSocket.connect/read/write.
            // Do not wait for the worker executor or disable the watchdog first.
            if (socket != null) {
                release(socket);
            }
        } finally {
            // shutdown() retains the scheduled timeout if the immediate close
            // failed. It does not wait for either I/O or the worker executor.
            watchdog.shutdown();
        }
    }

    private static boolean closeQuietly(Closeable socket) {
        if (socket != null) {
            try {
                socket.close();
            } catch (Exception ignored) {
                // A close failure is never a physical printer acknowledgement.
                return false;
            }
        }
        return true;
    }
}
