package org.libreoffice.androidlib;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.webkit.MimeTypeMap;

import androidx.core.content.FileProvider;

import java.io.File;

public final class DocumentShareHelper {
    private DocumentShareHelper() {
    }

    public static void shareDocument(Activity activity, Uri sourceUri, File tempFile) {
        if (activity == null) {
            return;
        }
        new Thread(() -> {
            try {
                String name = null;
                if (sourceUri != null) {
                    try (android.database.Cursor cursor = activity.getContentResolver().query(sourceUri,
                            new String[]{android.provider.OpenableColumns.DISPLAY_NAME}, null, null, null)) {
                        if (cursor != null && cursor.moveToFirst()) name = cursor.getString(0);
                    } catch (Exception ignored) { }
                    if ((name == null || name.isEmpty()) && "file".equals(sourceUri.getScheme()))
                        name = new File(sourceUri.getPath()).getName();
                }
                if (name == null || name.isEmpty()) name = tempFile != null ? tempFile.getName() : "document";
                name = name.replaceAll("[\\\\/:*?\"<>|]+", "_");
                File directory = new File(activity.getCacheDir(), "share/" + java.util.UUID.randomUUID());
                if (!directory.mkdirs()) throw new java.io.IOException("Cannot prepare share directory");
                File named = new File(directory, name);
                try (java.io.InputStream input = tempFile != null && tempFile.exists()
                        ? new java.io.FileInputStream(tempFile) : activity.getContentResolver().openInputStream(sourceUri);
                     java.io.OutputStream output = new java.io.FileOutputStream(named)) {
                    if (input == null) throw new java.io.IOException("Cannot read document");
                    byte[] buffer = new byte[65536]; int count;
                    while ((count = input.read(buffer)) != -1) output.write(buffer, 0, count);
                }
                Uri shareUri = FileProvider.getUriForFile(activity, activity.getPackageName() + ".fileprovider", named);
                String type = guessMimeType(shareUri);
                final String mime = type != null ? type : "application/octet-stream";
                activity.runOnUiThread(() -> {
                    if (activity.isFinishing()) return;
                    Intent intent = new Intent(Intent.ACTION_SEND).setType(mime);
                    intent.putExtra(Intent.EXTRA_STREAM, shareUri);
                    intent.setClipData(android.content.ClipData.newRawUri("document", shareUri));
                    intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                    activity.startActivity(Intent.createChooser(intent, "分享文档"));
                });
            } catch (Exception e) {
                android.util.Log.w("DocumentShare", "share_prepare_failed", e);
                activity.runOnUiThread(() -> android.widget.Toast.makeText(activity,
                        "文件分享失败，请重试", android.widget.Toast.LENGTH_SHORT).show());
            }
        }, "document-share").start();
    }

    private static String guessMimeType(Uri uri) {
        String ext = MimeTypeMap.getFileExtensionFromUrl(uri.toString());
        if (ext == null || ext.isEmpty()) {
            return null;
        }
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext.toLowerCase());
    }
}
