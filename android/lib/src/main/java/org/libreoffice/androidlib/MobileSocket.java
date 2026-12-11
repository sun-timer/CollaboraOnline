package org.libreoffice.androidlib;

import android.util.Log;
import android.webkit.WebResourceResponse;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.PipedInputStream;
import java.io.PipedOutputStream;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.Set;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.RejectedExecutionException;

/**
 * Used to send messages to the webview from the native parts of the app
 *
 * This was previously done with loadUrl("javascript:window.TheFakeWebSocket.onmessage([...someData...])") but that was very slow
 *
 * This code connects to MobileSocket (a class based on ProxySocket which is used to workaround restrictive firewalls that do not
 * allow websocket use). MobileSocket is also used on iOS by the similarly-named MobileSocket Objective C interface
 *
 * Return messages are still sent via calling native methods from JS rather than by sending through the MobileSocket. That's because in
 * Android it is not possible to read the body of an intercepted request, which prevents you from implementing the other side of the
 * ProxySocket protocol. Similarly, long-running HTTP requests which continually receive partial data were ruled out as Android doesn't
 * reliably send partial responses immediately.
 */
public class MobileSocket {
    public interface Callback {
        void call();
    }

    int serial = 0;
    private final BlockingQueue<byte[]> sendingMessages;
    private final ExecutorService socketMessageExecutor;
    private final Object lifecycleLock = new Object();
    // Includes queued responses, so close() also releases tasks that never start.
    private final Set<PipedOutputStream> responseOutputs = new HashSet<>();
    private volatile boolean closed;

    private static String LOGTAG = MobileSocket.class.getSimpleName();

    public MobileSocket() {
        sendingMessages = new LinkedBlockingQueue<>();
        socketMessageExecutor = Executors.newFixedThreadPool(1);
    }

    public void sendMessage(byte[] message, PipedOutputStream output) throws IOException {
        this.serial = this.serial + 1;

        byte[] serialString = Integer.toString(this.serial, 16).getBytes();
        byte[] sizeString = Integer.toString(message.length, 16).getBytes();

        ByteBuffer header = ByteBuffer.allocate(
                1 /* type */
                        + 2 /* hexadecimal preamble */
                        + serialString.length
                        + 1 /* hexadecimal end */
                        + 2 /* hexadecimal preamble */
                        + sizeString.length
                        + 1 /* hexadecimal end */
        );

        boolean binary = false;
        for (byte b : message) {
            if (b == '\n') {
                binary = true;
                break;
            }
        }

        header.put((byte) (binary ? 'B' : 'T'));

        // Preamble
        header.put((byte) '0');
        header.put((byte) 'x');

        header.put(serialString);
        header.put((byte) '\n'); // End of serial

        // Preamble
        header.put((byte) '0');
        header.put((byte) 'x');

        header.put(sizeString);
        header.put((byte) '\n'); // End of size

        output.write(header.array());
        output.write(message);
        output.write((byte) '\n'); // End of message
    }

    public void flushMessageBuffer(PipedOutputStream output) throws IOException {
        ArrayList<byte[]> messages = new ArrayList<>();
        sendingMessages.drainTo(messages);

        if (!messages.isEmpty()) {
            Log.d(LOGTAG, "Flushing " + messages.size() + " messages that were queued for MobileSocket sending");
        }

        for (byte[] message : messages) {
            if (closed) {
                break;
            }
            sendMessage(message, output);
        }
    }

    public void queueSend(byte[] message, Callback callback) throws InterruptedException {
        synchronized (lifecycleLock) {
            if (closed) {
                return;
            }
            sendingMessages.put(message);
        }
        // Do not hold the lifecycle lock while calling back into the Activity.
        callback.call();
    }

    public boolean hasPendingMessages() {
        return !closed && !sendingMessages.isEmpty();
    }

    public WebResourceResponse open() {
        if (closed) {
            return COWebViewClient.response(410, "Gone");
        }
        this.serial = 0;

        byte[] name = "mobile".getBytes();
        return COWebViewClient.response(
                200,
                "OK",
                new ByteArrayInputStream(name),
                name.length
        );
    }

    public WebResourceResponse write() {
        synchronized (lifecycleLock) {
            if (closed) {
                return COWebViewClient.response(410, "Gone");
            }

            final PipedOutputStream output = new PipedOutputStream();
            try {
                final PipedInputStream data = new PipedInputStream(output);
                responseOutputs.add(output);
                try {
                    socketMessageExecutor.execute(() -> {
                        // WebView owns the read end and may close it on navigation/cancellation.
                        // Always close the write end, including when a partial write fails.
                        try (PipedOutputStream responseOutput = output) {
                            if (!closed) {
                                flushMessageBuffer(responseOutput);
                            }
                        } catch (IOException e) {
                            Log.w(LOGTAG, "mobile_socket_write_aborted reason="
                                    + (closed ? "socket_closed" : "response_pipe_closed")
                                    + " error=" + e.getMessage());
                        } finally {
                            synchronized (lifecycleLock) {
                                responseOutputs.remove(output);
                            }
                        }
                    });
                } catch (RejectedExecutionException e) {
                    responseOutputs.remove(output);
                    closeOutput(output);
                    data.close();
                    Log.w(LOGTAG, "mobile_socket_write_aborted reason=executor_stopped");
                    return COWebViewClient.response(410, "Gone");
                }
                return COWebViewClient.response(200, "OK", data);
            } catch (IOException e) {
                responseOutputs.remove(output);
                closeOutput(output);
                Log.e(LOGTAG, "mobile_socket_write_aborted reason=pipe_init_failed", e);
                return COWebViewClient.response(500, "Internal Server Error");
            }
        }
    }

    /** End this WebView's socket without waiting for a response reader on the UI thread. */
    public void close() {
        final ArrayList<PipedOutputStream> outputs;
        final int pendingMessages;
        synchronized (lifecycleLock) {
            if (closed) {
                return;
            }
            closed = true;
            pendingMessages = sendingMessages.size();
            sendingMessages.clear();
            outputs = new ArrayList<>(responseOutputs);
            responseOutputs.clear();
            // Interrupt a writer blocked by an abandoned pipe; discard queued flush tasks.
            socketMessageExecutor.shutdownNow();
        }
        for (PipedOutputStream output : outputs) {
            closeOutput(output);
        }
        Log.i(LOGTAG, "mobile_socket_closed pendingMessages=" + pendingMessages
                + " responsePipes=" + outputs.size());
    }

    private static void closeOutput(PipedOutputStream output) {
        try {
            output.close();
        } catch (IOException e) {
            Log.w(LOGTAG, "mobile_socket_close_failed", e);
        }
    }
}
