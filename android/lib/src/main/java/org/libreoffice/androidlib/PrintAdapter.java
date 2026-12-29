/* -*- Mode: Java; tab-width: 4; indent-tabs-mode: nil; c-basic-offset: 4 -*- */
/*
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */

package org.libreoffice.androidlib;

import android.graphics.Bitmap;
import android.graphics.Rect;
import android.graphics.pdf.PdfDocument;
import android.os.Bundle;
import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;
import android.print.PageRange;
import android.print.PrintAttributes;
import android.print.PrintDocumentAdapter;
import android.print.PrintDocumentInfo;
import android.util.Log;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;

public class PrintAdapter extends PrintDocumentAdapter {
    private static final String TAG = "PrintAdapter";

    private final LOActivity mainActivity;
    private final String jobName;
    private final File printDocFile;
    private volatile boolean exportReady;

    PrintAdapter(LOActivity mainActivity) {
        this(mainActivity, "finalPrint");
    }

    PrintAdapter(LOActivity mainActivity, String jobName) {
        this.mainActivity = mainActivity;
        printDocFile = new File(mainActivity.getCacheDir(), "print-" + java.util.UUID.randomUUID() + ".pdf");
        this.jobName = (jobName == null || jobName.trim().isEmpty()) ? "finalPrint" : jobName.trim();
    }

    static boolean writeSlides(LOActivity activity, File file, CancellationSignal cancel) {
        int count = 1, session = 0;
        PdfDocument pdf = new PdfDocument();
        try {
            for (int part = 0; part < count; part++) {
                if (cancel.isCanceled() || activity.isFinishing() || activity.isDestroyed()) return false;
                int[] frame = activity.renderPrintSlide(part, session);
                if (frame == null || cancel.isCanceled()) return false;
                int w = frame[0], h = frame[1];
                if (part > 0 && count != frame[2]) return false;
                count = frame[2];
                session = frame[3];
                int width = Math.max(1, w / 2), height = Math.max(1, h / 2);
                Bitmap bitmap = Bitmap.createBitmap(frame, 4, w, w, h, Bitmap.Config.ARGB_8888);
                PdfDocument.Page page = pdf.startPage(
                        new PdfDocument.PageInfo.Builder(width, height, part + 1).create());
                try {
                    page.getCanvas().drawBitmap(bitmap, null, new Rect(0, 0, width, height), null);
                } finally {
                    pdf.finishPage(page);
                    bitmap.recycle();
                }
            }
            if (cancel.isCanceled()) return false;
            try (FileOutputStream stream = new FileOutputStream(file)) {
                pdf.writeTo(stream);
            }
            return true;
        } catch (IOException e) {
            Log.e(TAG, "print_slides_failed", e);
            return false;
        } finally {
            pdf.close();
        }
    }

    @Override
    public void onFinish() {
        if (printDocFile.exists() && !printDocFile.delete()) {
            Log.w(TAG, "print_cache_cleanup_failed");
        }
        super.onFinish();
    }

    @Override
    public void onLayout(PrintAttributes oldAttributes, PrintAttributes newAttributes,
                         CancellationSignal cancellationSignal, LayoutResultCallback callback,
                         Bundle extras) {
        if (cancellationSignal.isCanceled()) {
            callback.onLayoutCancelled();
            return;
        }
        final File outFile = printDocFile;

        if (exportReady && outFile.exists() && outFile.length() > 0) {
            PrintDocumentInfo info = new PrintDocumentInfo.Builder(jobName + ".pdf")
                    .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT)
                    .setPageCount(PrintDocumentInfo.PAGE_COUNT_UNKNOWN)
                    .build();
            callback.onLayoutFinished(info, !newAttributes.equals(oldAttributes));
            return;
        }

        // Export off the UI thread so Impress/Writer/Calc PDF generation never blocks
        // or races on the main thread.
        new Thread(() -> {
            boolean ok = false;
            try {
                ok = mainActivity.exportDocumentToPdfForPrint(outFile, cancellationSignal);
            } catch (Throwable t) {
                Log.e(TAG, "print_export_exception", t);
            }
            final boolean exported = ok;
            mainActivity.runOnUiThread(() -> {
                if (cancellationSignal.isCanceled()) {
                    callback.onLayoutCancelled();
                    return;
                }
                if (!exported) {
                    callback.onLayoutFailed("导出打印文件失败");
                    return;
                }
                exportReady = true;
                PrintDocumentInfo info = new PrintDocumentInfo.Builder(jobName + ".pdf")
                        .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT)
                        .setPageCount(PrintDocumentInfo.PAGE_COUNT_UNKNOWN)
                        .build();
                callback.onLayoutFinished(info, true);
            });
        }, "cool-print-export").start();
    }

    @Override
    public void onWrite(PageRange[] pages, ParcelFileDescriptor destination,
                        CancellationSignal cancellationSignal, WriteResultCallback callback) {
        if (cancellationSignal.isCanceled()) {
            callback.onWriteCancelled();
            return;
        }
        File source = printDocFile;
        if (source == null || !source.exists() || source.length() == 0) {
            callback.onWriteFailed("打印文件不可用");
            return;
        }
        InputStream in = null;
        OutputStream out = null;
        try {
            in = new FileInputStream(source);
            out = new FileOutputStream(destination.getFileDescriptor());

            byte[] buf = new byte[16384];
            int size;
            while ((size = in.read(buf)) >= 0 && !cancellationSignal.isCanceled()) {
                out.write(buf, 0, size);
            }
            out.flush();

            if (cancellationSignal.isCanceled()) {
                callback.onWriteCancelled();
            } else {
                callback.onWriteFinished(new PageRange[]{PageRange.ALL_PAGES});
            }
        } catch (IOException e) {
            Log.e(TAG, "print_write_failed", e);
            callback.onWriteFailed(e.getMessage());
        } finally {
            if (in != null) {
                try { in.close(); } catch (IOException ignored) {}
            }
            if (out != null) {
                try { out.close(); } catch (IOException ignored) {}
            }
        }
    }
}
/* vim:set shiftwidth=4 softtabstop=4 expandtab: */
